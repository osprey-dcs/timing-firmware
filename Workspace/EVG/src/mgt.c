/*
 * MIT License
 *
 * Copyright (c) 2025 Osprey DCS
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to deal
 * in the Software without restriction, including without limitation the rights
 * to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 * copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in
 * all copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 * SOFTWARE.
 */

/*
 * Multi-Gigabit Transceiver control
 */

#include <stdio.h>
#include <xparameters.h>
#include "eyescan.h"
#include "gpio.h"
#include "mgt.h"
#include "util.h"

// GPIO_IDX_MGT_CSR
//   request clear of PLL loss-of-lock
#define CSR_W_LOL_CLEAR         0x20000000
//                              0x18000000
#define CSR_W_SEL(C) (((C)&0x7)<<27)
//   commands applied to select channel mask
#define CSR_W_LOOPBACK          0x04000000
#define CSR_W_LANE_RXSLIDE      0x02000000
#define CSR_W_TX_LANE_POWERDOWN 0x01000000
#define CSR_W_RX_LANE_POWERDOWN 0x00800000
#define CSR_W_RX_LANE_RESET     0x00400000
#define CSR_W_TX_SOFT_RESET     0x00200000
#define CSR_W_RX_SOFT_RESET     0x00100000
#define CSR_W_CHAN_MASK         0x000000FF
// global status
#define CSR_R_LOL_LATCHED               0x20000000
#define CSR_R_QPLL1_LOCKED              0x08000000
#define CSR_R_QPLL1_REFCLK_LOST         0x04000000
#define CSR_R_QPLL0_LOCKED              0x02000000
#define CSR_R_QPLL0_REFCLK_LOST         0x01000000
// per-channel status
#define CSR_R_TX_LANE_RESET_DONE        0x00080000
#define CSR_R_RX_LANE_RESET_DONE        0x00040000
#define CSR_R_RX_LANE_FSM_RESET_DONE    0x00020000
#define CSR_R_TX_LANE_FSM_RESET_DONE    0x00010000
// per-channel digital monitor
#define CSR_R_DMON                      0x000000ff

#define PLLS_LOCKED    (CSR_R_QPLL1_LOCKED | CSR_R_QPLL0_LOCKED)
#define PLLS_REFCLK_LOST (CSR_R_QPLL1_REFCLK_LOST|CSR_R_QPLL0_REFCLK_LOST)
#define FSM_RESET_DONE (CSR_R_RX_FSM_RESET_DONE | CSR_R_TX_FSM_RESET_DONE)

// GPIO_IDX_MGT_DRP
// [30] - set for write transaction, clear for read
// [29:27] - W MGT channel select
// [24:16] - W address (9 bits)
// [15:0] - R/W data
#define DRP_W_WRITE         0x40000000
#define DRP_W_SEL(N)        (((N)&0x7)<<27u)
#define DRP_W_ADDR(A)       (((A)&0x1ff)<<16u)
#define DRP_RW_DATA_MASK    0xFFFF
//                          0x18000000
#define DRP_W_SEL_MASK      (0x7 << DRP_W_SEL_SHIFT)

#define DRP_R_BUSY          0x80000000

/*
#define LOOBPACK_NONE       0
#define LOOBPACK_NEAR_PCS   1
#define LOOBPACK_NEAR_PMA   2
#define LOOBPACK_FAR_PMA    4
#define LOOBPACK_FAR_PCS    6
*/

#define DRP_REG_PCS_RSVD_ATTR_15_0 (0x6f)
#define DRP_REG_DMONITOR_CFG_15_0  (0x86)
#define DRP_REG_DMONITOR_CFG_23_16 (0x87)
#define DRP_REG_RX_DEBUG_CFG       (0xa5)

/*
 * For now, start by assuming that all lanes are active
 */
static uint32_t activeRx = ((1UL << CFG_MGT_COUNT) - 1);

static void
mgtShowLinkStatus(void)
{
    printf("MGT links up: %02X\n", GPIO_READ(GPIO_IDX_LINK_STATUS));
}

void
mgtShowStatus(void)
{
    int mgtIndex;
    uint32_t csr;
    for(mgtIndex = 0 ; mgtIndex < CFG_MGT_COUNT ; mgtIndex++) {
        GPIO_WRITE(GPIO_IDX_MGT_CSR, CSR_W_SEL(mgtIndex));
        csr = GPIO_READ(GPIO_IDX_MGT_CSR);
        printf("MGT %d: %04X:%04X\n", mgtIndex, csr >> 16, csr & 0xFFFF);
    }
    mgtShowLinkStatus();
}

static enum {
    rstIdle,
    rstApply,
    rstWait1,
    rstAgain,
    rstWait2,
} mgtRst = rstIdle;

static uint32_t mgtRstCount;

void
mgtInit(void)
{
    // we initialize with U2 selecting the local 125MHz crystal.  So we know it will lock.
    uint32_t csr, then = microsecondsSinceBoot();
    for (;;) {
        csr = GPIO_READ(GPIO_IDX_MGT_CSR);
        if ((csr & PLLS_LOCKED) == PLLS_LOCKED) {
            break;
        }
        if ((microsecondsSinceBoot() - then) > 1000000) {
            printf("Warning -- MGT PLL unlocked: %08X\n", csr);
            break;
        }
    }

    GPIO_WRITE(GPIO_IDX_MGT_CSR, CSR_W_RX_LANE_RESET |
                                 CSR_W_RX_LANE_POWERDOWN | 0);
    GPIO_WRITE(GPIO_IDX_MGT_CSR, CSR_W_TX_SOFT_RESET | CSR_W_RX_SOFT_RESET);
    microsecondSpin(100);
    eyescanInit();

    /*
     * Enable all transmitters and first receiver
     * FIXME -- transmitters should be enabled only on event generator.
     * FIXME -- receiver operation seems flakey when any are powered down (!!!)
     */
    mgtSetActiveTx((1UL << CFG_MGT_COUNT) - 1);
    mgtSetActiveRx((1UL << CFG_MGT_COUNT) - 1);

    /*
     * Must reset PMA after enabling eye scan hardware
     */
    GPIO_WRITE(GPIO_IDX_MGT_CSR, CSR_W_RX_LANE_RESET|((1UL<<CFG_MGT_COUNT)-1));
    microsecondSpin(1);
    // deassert resets, attempt to clear ref. clock loss-of-lock latch
    GPIO_WRITE(GPIO_IDX_MGT_CSR, CSR_W_RX_LANE_RESET | CSR_W_LOL_CLEAR);

    for(unsigned i=0; i<CFG_MGT_COUNT; i++) {
        int temp = mgtDRPread(i, DRP_REG_PCS_RSVD_ATTR_15_0);
        if(temp<0) {
            printf("ERROR %s oops\n", __func__);
            break; //oops
        }
        // from UG476 section on Digital Monitor setup
        // set PCS_RSVD_ATTR[6:4] = 0b100
        temp = (temp & ~0x70) | 0x40;
        mgtDRPwrite(i, DRP_REG_PCS_RSVD_ATTR_15_0, temp);

        // special... DMONITOR_CFG=1 to monitor RX CDR phase wrt. ref. clock
        mgtDRPwrite(i, DRP_REG_DMONITOR_CFG_23_16, 0x0000);
        mgtDRPwrite(i, DRP_REG_DMONITOR_CFG_15_0 , 0x0001); // 0x8101

        temp = mgtDRPread(i, DRP_REG_RX_DEBUG_CFG);
        printf("RX_DEBUG_CFG %d\n", temp);
    }

    mgtRst = rstIdle;
}

void mgtReset(void)
{
    if(mgtRst==rstIdle)
        mgtRst = rstApply;
}

// Test if channels TX/RX reset FSMs are not complete
static
unsigned mgtRstBusy()
{
    uint32_t busy = 0;
    for(unsigned i=0; i<CFG_MGT_COUNT; i++) {
        GPIO_WRITE(GPIO_IDX_MGT_CSR, CSR_W_SEL(i));
        uint32_t csr = GPIO_READ(GPIO_IDX_MGT_CSR);
        const uint32_t doneMask = CSR_R_RX_LANE_FSM_RESET_DONE|CSR_R_TX_LANE_FSM_RESET_DONE;
        if((csr&doneMask) != doneMask) {
            busy |= 1u<<i;
        }
    }
    return busy;
}

/*
 * Report link status changes
 */
void
mgtCrank(void)
{
    unsigned int isUp;
    static unsigned int wasUp = ~0;
    uint32_t now = microsecondsSinceBoot();
    static uint32_t then;

    switch(mgtRst) {
    case rstIdle:
        if(GPIO_READ(GPIO_IDX_MGT_CSR) & CSR_R_LOL_LATCHED) {
            mgtRst = rstApply;
            // if(debugFlags & DEBUGFLAG_MGT)
            printf("MGT ref. clk. lost, being reset\n");
        }
        break;
    case rstApply:
    case rstAgain:
        printf("MGT reset apply %d\n", mgtRst);
        GPIO_WRITE(GPIO_IDX_MGT_CSR, CSR_W_RX_LANE_RESET |
                                         CSR_W_RX_LANE_POWERDOWN | 0);
        GPIO_WRITE(GPIO_IDX_MGT_CSR, CSR_W_TX_SOFT_RESET | CSR_W_RX_SOFT_RESET);
        if(mgtRst==rstApply)
            mgtRst = rstWait1;
        else
            mgtRst = rstWait2;
        break;
    case rstWait1:
        if(!mgtRstBusy()) {
            /* HACK: empirically, a reset started while the ref. clock is absent
             *       will complete after it becomes present, but sometimes something
             *       goes wrong.  The symptom is all status ok, but no TX optical
             *       power.  With 8 channels, sometimes one or two will be left in
             *       this state.  QSFP monitoring shows that TX power blinking on and off
             *       during the reset process.  I suspect issue is when in the FSM phase(s)
             *       the ref. clock re-appears.
             *
             *       To work around, wait for the ref. clock to re-appear, and all channels
             *       report to have completed reset.  Then start a new reset sequence
             *       with the ref. clock present from the beginning.
             */
            printf("MGT reset ready %d\n", mgtRst);
            mgtRst = rstAgain;
        }
        break;
    case rstWait2:
        if(!mgtRstBusy()) {
            printf("MGT reset ready %d\n", mgtRst);
            microsecondSpin(100); // paranoia
            eyescanInit();
            // Must reset PMA after enabling eye scan hardware
            GPIO_WRITE(GPIO_IDX_MGT_CSR, CSR_W_RX_LANE_RESET|((1UL<<CFG_MGT_COUNT)-1));
            microsecondSpin(1);
            // deassert resets, attempt to clear ref. clock loss-of-lock latch
            GPIO_WRITE(GPIO_IDX_MGT_CSR, CSR_W_RX_LANE_RESET | CSR_W_LOL_CLEAR);

            mgtRst = rstIdle;
            mgtRstCount++;
            printf("MGT reset complete\n");
        }
        break;
    }

    if ((now - then) < 100000) {
        return;
    }
    isUp = GPIO_READ(GPIO_IDX_LINK_STATUS) & activeRx;
    if ((debugFlags & DEBUGFLAG_MGT) && (isUp != wasUp)) {
        mgtShowLinkStatus();
    }
    wasUp = isUp;
    then = now;
}

uint32_t
mgtFetchSysmon(unsigned int index)
{
    switch (index) {
    case 0: return GPIO_READ(GPIO_IDX_LINK_STATUS);
    case 1: return GPIO_READ(GPIO_IDX_MGT_CSR);
    case 2: return mgtRstCount;
    case 4 ... 12: {
        int v = mgtDmonRead(index-4);
        if(v<0)
            return 0x3f;
        return v&0x7f;
    }
    case MGTMON_SIZE...0xff: // compile error if SIZE too small
    default: return 0xdeadbeef;
    }
}

void
mgtSetLoopback(int mgtIndex, int loopback) // TODO: LOOBPACK_* ?
{
    if ((mgtIndex < 0) || (mgtIndex >= CFG_MGT_COUNT)) {
        return;
    }
    GPIO_WRITE(GPIO_IDX_MGT_CSR, CSR_W_LOOPBACK | CSR_W_SEL(mgtIndex) | (loopback & 0x7));
}

void
mgtSetActiveRx(uint32_t active)
{
    uint32_t idleRx;
    /*
     * First channel (EVR) is always active
     */
    activeRx = (active | 0x1) & ((1UL << CFG_MGT_COUNT) - 1);
    idleRx = ~activeRx & ((1UL << CFG_MGT_COUNT) - 1);
    GPIO_WRITE(GPIO_IDX_MGT_CSR, CSR_W_RX_LANE_POWERDOWN | idleRx);
}

void
mgtSetActiveTx(uint32_t active)
{
    uint32_t idleTx;
    idleTx = ~active & ((1UL << CFG_MGT_COUNT) - 1);
    GPIO_WRITE(GPIO_IDX_MGT_CSR, CSR_W_TX_LANE_POWERDOWN | idleTx);
}

void
mgtDRPwrite(int mgtIndex, int drpAddress, int value)
{
    if ((mgtIndex < 0) || (mgtIndex >= CFG_MGT_COUNT)) {
        return;
    }
    if (debugFlags & DEBUGFLAG_MGT) {
        printf("MGT %d %03X <- %04X\n", mgtIndex, drpAddress, value);
    }
    GPIO_WRITE(GPIO_IDX_MGT_DRP, DRP_W_WRITE |
                                 DRP_W_SEL(mgtIndex) |
                                 DRP_W_ADDR(drpAddress) |
                                 (value & DRP_RW_DATA_MASK));
    while (GPIO_READ(GPIO_IDX_MGT_DRP) & DRP_R_BUSY) continue;
}

int
mgtDRPread(int mgtIndex, int drpAddress)
{
    uint32_t csr;
    if ((mgtIndex < 0) || (mgtIndex >= CFG_MGT_COUNT)) {
        return -1;
    }
    GPIO_WRITE(GPIO_IDX_MGT_DRP, DRP_W_SEL(mgtIndex) | DRP_W_ADDR(drpAddress));
    while ((csr = GPIO_READ(GPIO_IDX_MGT_DRP)) & DRP_R_BUSY) continue;
    if (debugFlags & DEBUGFLAG_MGT) {
        printf("MGT %d %03X -> %04X\n", mgtIndex, drpAddress,
                                                    csr & DRP_RW_DATA_MASK);
    }
    return csr & DRP_RW_DATA_MASK;
}

int mgtDmonRead(int mgtIndex)
{
    if ((mgtIndex < 0) || (mgtIndex >= CFG_MGT_COUNT)) {
        return -1;
    }

    GPIO_WRITE(GPIO_IDX_MGT_CSR, CSR_W_SEL(mgtIndex));
    return GPIO_READ(GPIO_IDX_MGT_CSR) & CSR_R_DMON;
}
