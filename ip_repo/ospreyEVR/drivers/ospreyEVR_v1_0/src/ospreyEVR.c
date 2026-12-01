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
 * Basic MRF-compatible event receiver
 * Assume only one per processor
 */
#include <stdint.h>
#include <xil_io.h>
#include <xil_printf.h>
#include <xparameters.h>
#include "ospreyEVR.h"

#define printf xil_printf

#define MAX_OUTPUTS 24

// when reading see: OSPREY_EVR_STATUS_*
// when writing see: OSPREY_EVR_CONTROL_*
#define REG_OFFSET_CSR              (0*4)
// read/write logical to physical mapping.
// write only
// [23:16] - physical output index
//   [7:0] - logical output index
// indicies in the range 0 to ouputCount-1
// resulting mapping must be 1-to-1
#define REG_OFFSET_RAVEL            (1*4)
// second part of current timestamp
#define REG_OFFSET_SECONDS          (2*4)
// sub-seconds part of current timestamp
#define REG_OFFSET_TICKS            (3*4)
// Write to update a single action bit.
//  Also stores selects event index for readback
// [17:16] - Update command
//           0b00 - no action
//           0b10 - set
//           0bx1 - clear
//  [15:8] - action bit index
//   [7:0] - event code
// Read
//  [31:0] - action bit mask for selected event code
#define REG_OFFSET_ACTION           (4*4)
// Read head entry in FIFO
// Updates *_SECONDS and *_TICKS as a side effect
// See: FIFO_EVENT_EVENT_*
// [31] queue not empty
// [30] queue in overflow
// [7:0] event code
#define REG_OFFSET_FIFO_EVENT       (5*4)
#define REG_OFFSET_FIFO_SECONDS     (6*4)
#define REG_OFFSET_FIFO_TICKS       (7*4)
// output mux
// write a value from 0 to ouputCount-1
// effects subsequent access of CONTROL/DELAY/WIDTH
#define REG_OFFSET_OUTPUT_SELECT    (8*4)
// [18:16] - output source selection
//    0 - Force low
//    1 - Pulse sequence
//    3 - DBus bit (output N linked to dbus bit N)
//    7 - Force high
// [15:8] - falling edge bit pattern
//  [7:0] - rising edge bit pattern
//  For bit patterns, only lower serdesFactor bits are used
#define REG_OFFSET_OUTPUT_CONTROL   (9*4)
// Delay in ticks betwen action and rising edge
#define REG_OFFSET_PULSE_DELAY     (10*4)
// Delay after rising edge
#define REG_OFFSET_PULSE_WIDTH     (11*4)
// Distributed buffer control/status
// Status:
//    [15:0] - received packet size
//      [16] - packet reception error
//      [17] - packet larger than buffer
//      [18] - packet arrived while processor owns memory
//      [19] - packet received
// Control:
//      [31] - Acknowledge packet reception (hand memory back to firmware)
#define REG_OFFSET_DBUF_CSR        (12*4)
// ClkDivider division factor
//   [31:16] - # of ticks low  (0 -> 1 tick)
//    [15:0] - # of ticks high (0 -> 1 tick)
#define REG_OFFSET_CLKDIV       (13*4)
#define DBUF_OFFSET                0x8000

#define FIFO_EVENT_EVENT_PENDING 0x80000000
#define FIFO_EVENT_FIFO_OVERFLOW 0x40000000
#define FIFO_EVENT_EVENT_MASK    0xFF

struct evrInfo {
    uint32_t     baseAddr;
    int          dbufAddrWidth;
    int          outputCount;
    unsigned int serdesFactor;
    ospreyEVROutputSource     source[MAX_OUTPUTS];
    uint32_t     delays[MAX_OUTPUTS];
    uint32_t     widths[MAX_OUTPUTS];
    uint16_t     divider[MAX_OUTPUTS]; // 0 -> 65535
};
static struct evrInfo evrInfo;

static void
setOutput(int output)
{
    uint32_t delay = evrInfo.delays[output];
    uint32_t width = evrInfo.widths[output];
    uint32_t mask = (1 << evrInfo.serdesFactor) - 1;

    if (width < evrInfo.serdesFactor) width = evrInfo.serdesFactor;
    uint32_t leadingZeros = delay % evrInfo.serdesFactor;
    uint32_t remainingWidth = width - (evrInfo.serdesFactor - leadingZeros);

    Xil_Out32(evrInfo.baseAddr + REG_OFFSET_OUTPUT_SELECT, output);
    ospreyEVROutputSource src = evrInfo.source[output];
    uint32_t div = evrInfo.divider[output]+1;
    if(src==ospreyEVROutputClk && div!=1)
        src--; // use divider
    {
        uint32_t firstWord = (mask << leadingZeros) & mask;
        uint32_t trailingOnes = remainingWidth % evrInfo.serdesFactor;
        uint32_t lastWord = mask >> (evrInfo.serdesFactor - trailingOnes);
        uint32_t control = (src<<16) | (lastWord<<8) | firstWord;
        Xil_Out32(evrInfo.baseAddr + REG_OFFSET_OUTPUT_CONTROL, control);
    }
    {
        uint32_t delayCounter = delay / evrInfo.serdesFactor;
        Xil_Out32(evrInfo.baseAddr + REG_OFFSET_PULSE_DELAY, delayCounter);
    }
    {
        uint32_t widthCounter = remainingWidth / evrInfo.serdesFactor;
        Xil_Out32(evrInfo.baseAddr + REG_OFFSET_PULSE_WIDTH, widthCounter);
    }
    {
        uint16_t divL = div>>1u, // /2
                 divH = divL + (div&1);
        Xil_Out32(evrInfo.baseAddr + REG_OFFSET_CLKDIV, (divL-1)<<16u | (divH-1));
        printf("QQ OUT%d src=%d L=%u H=%u\n", output, src, divL, divH);
    }
}

int
ospreyEVRInit(uint32_t baseAddress)
{
    switch(baseAddress) {
#if XPAR_OSPREYEVR_NUM_INSTANCES >= 1
    case XPAR_OSPREYEVR_0_S_AXI_BASEADDR:
#endif
#if XPAR_OSPREYEVR_NUM_INSTANCES >= 2
    case XPAR_OSPREYEVR_1_S_AXI_BASEADDR:
#endif
#if XPAR_OSPREYEVR_NUM_INSTANCES > 2
#  error too many ospreyEVR cores
#endif
        break;
    default:
        printf("ERROR %s(%08x) invalid addr\n", __func__, (unsigned)baseAddress);
        return -1;
    }
    evrInfo.baseAddr = baseAddress;
    uint32_t status = ospreyEVRStatus();
    unsigned outputCount = (status & OSPREY_EVR_STATUS_OUTPUT_COUNT_MASK) >>
                                           OSPREY_EVR_STATUS_OUTPUT_COUNT_SHIFT;
    if ((outputCount < 2) || (outputCount > MAX_OUTPUTS)) {
        printf("ERROR: %s invalid outputCount %d\n", __func__, MAX_OUTPUTS);
        return -2;
    }
    evrInfo.outputCount = outputCount;
    evrInfo.serdesFactor = (status & OSPREY_EVR_STATUS_SERDES_FACTOR_MASK) >>
                                          OSPREY_EVR_STATUS_SERDES_FACTOR_SHIFT;
    evrInfo.dbufAddrWidth = (status & OSPREY_EVR_STATUS_DBUF_ADDR_WIDTH_MASK) >>
                                         OSPREY_EVR_STATUS_DBUF_ADDR_WIDTH_SHIFT;
    printf("%s(0x%08x, #out=%u, serdes=%u dbufW=%u)\n", __func__, (unsigned)baseAddress,
           evrInfo.outputCount, evrInfo.serdesFactor, evrInfo.dbufAddrWidth);
    return 0;
}

unsigned int ospreyEVRNumOutputs()
{
    if (!evrInfo.baseAddr) return 0;
    return evrInfo.outputCount;
}

int ospreyEVRRemapOutput(unsigned int logical, unsigned int physical)
{
    if (!evrInfo.baseAddr || logical >= evrInfo.outputCount || physical >= evrInfo.outputCount) return -1;

    Xil_Out32(evrInfo.baseAddr + REG_OFFSET_RAVEL, (physical<<16) | logical);
    return 0;
}

int
ospreyEVRStatus(void)
{
    if (!evrInfo.baseAddr) return -1;
    return Xil_In32(evrInfo.baseAddr + REG_OFFSET_CSR);
}

int
ospreyEVRSetEventAction(int event, uint32_t action)
{
    if ((event <= 0) || (event >= 255)) return -1;
    // read back current mask
    Xil_Out32(evrInfo.baseAddr + REG_OFFSET_ACTION, event);
    unsigned current = Xil_In32(evrInfo.baseAddr + REG_OFFSET_ACTION);
    for(unsigned bit=0; bit<32; bit++, action>>=1, current>>=1) {
        if((action&1) == (current&1))
            continue;

        // update
        Xil_Out32(evrInfo.baseAddr + REG_OFFSET_ACTION, event | (bit<<8) | (0x10000 << (action&1)));
    }
    return 0;
}

static int
isValidOutput(int output)
{
    if ((output < 0)
     || (output >= evrInfo.outputCount)) return 0;
    return 1;
}

int
ospreyEVRSelectOutputSource(int output, ospreyEVROutputSource source)
{
    if (!isValidOutput(output)) return -1;
    evrInfo.source[output] = source;
    setOutput(output);
    return 0;
}

int
ospreyEVRSetPulseDelay(int output, uint32_t delay)
{
    if (!isValidOutput(output)) return -1;
    evrInfo.delays[output] = delay;
    setOutput(output);
    return 0;
}

int
ospreyEVRSetPulseWidth(int output, uint32_t width)
{
    if (!isValidOutput(output)) return -1;
    evrInfo.widths[output] = width;
    setOutput(output);
    return 0;
}

int
ospreyEVRSetClkDivider(int output, uint32_t div)
{
    if (!isValidOutput(output)) return -1;
    if (div==0) div = 1;
    div--;
    if(div > 0xffff)
        div = 0xffff;
    evrInfo.divider[output] = div;
    setOutput(output);
    return 0;
}

int
ospreyEVRGetClkDivider(int output)
{
    if (!isValidOutput(output)) return -1;
    return evrInfo.divider[output]+1;
}

int
ospreyEVRGetTime(uint32_t *seconds, uint32_t *ticks)
{
    int status = ospreyEVRStatus();
    int pass = 0;
    if ((status < 0)
     || ((status&(OSPREY_EVR_STATUS_TIMESTAMP_VALID|OSPREY_EVR_STATUS_LINK_UP))
            != (OSPREY_EVR_STATUS_TIMESTAMP_VALID|OSPREY_EVR_STATUS_LINK_UP))) {
        return -1;
    }
    uint32_t s0 = Xil_In32(evrInfo.baseAddr+REG_OFFSET_SECONDS);
    for (;;) {
        uint32_t t = Xil_In32(evrInfo.baseAddr+REG_OFFSET_TICKS);
        uint32_t s1 = Xil_In32(evrInfo.baseAddr+REG_OFFSET_SECONDS);
        if (s0 == s1) {
            if (seconds) *seconds = s1;
            if (ticks) *ticks = t;
            return 0;
        }
        if (++pass == 5) return -2;
        s0 = s1;
    }
}

int
ospreyEVRGetFifoEvent(uint32_t *seconds, uint32_t *ticks)
{
    if (!evrInfo.baseAddr) return 0;
    uint32_t eventReg = Xil_In32(evrInfo.baseAddr+REG_OFFSET_FIFO_EVENT);
    if ((eventReg & FIFO_EVENT_EVENT_PENDING) == 0) {
        if (seconds)
            *seconds = 0;
        if (ticks)
            *ticks = 0;
        return 0;
    }
    if (seconds) {
        *seconds = Xil_In32(evrInfo.baseAddr+REG_OFFSET_FIFO_SECONDS);
    }
    if (ticks) {
        *ticks = Xil_In32(evrInfo.baseAddr+REG_OFFSET_FIFO_TICKS);
    }
    return eventReg & FIFO_EVENT_EVENT_MASK;
}

volatile void *
ospreyEVRDbuf(void)
{
return (void *)(evrInfo.baseAddr + DBUF_OFFSET);
}

int
ospreyEVRDbufCapacity(void)
{
    return 1 << evrInfo.dbufAddrWidth;
}

static uint32_t
ospreyEVRDbufStatus(void)
{
    return Xil_In32(evrInfo.baseAddr+REG_OFFSET_DBUF_CSR);
}

int
ospreyEVRDbufValid(void)
{
    uint32_t status = ospreyEVRDbufStatus();
    if ((ospreyEVRDbufStatus() & OSPREY_EVR_DBUF_STATUS_RX_DONE)) {
        return status & OSPREY_EVR_DBUF_STATUS_COUNT_MASK;
    }
    return 0;
}

int
ospreyEVRDbufFault(void)
{
    return (ospreyEVRDbufStatus() & (OSPREY_EVR_DBUF_STATUS_RX_OVERRUN  |
                                     OSPREY_EVR_DBUF_STATUS_RX_OVERFLOW |
                                     OSPREY_EVR_DBUF_STATUS_RX_ERROR));
}

void
ospreyEVRDbufAcknowledge(void)
{
    Xil_Out32(evrInfo.baseAddr+REG_OFFSET_DBUF_CSR,
                                               OSPREY_EVR_DBUF_CSR_ACKNOWLEDGE);
}

/*
 * FEED I/O support
 */
#define F_REG_STATUS                      0
#define F_REG_NOW                         1
// ... 2
#define F_REG_NOUTPUT                     3
#define F_REG_RES_MULT                    4
#define F_REG_ACTIONS_BASE              100
#  define ACTIONS_SIZE 256
#define F_REG_OUTPUT_SELECT_BASE        400
#  define OUTPUT_SELECT_SIZE MAX_OUTPUTS
#define F_REG_PULSE_DELAY_BASE          432
#  define PULSE_DELAY_SIZE MAX_OUTPUTS
#define F_REG_PULSE_WIDTH_BASE          464
#  define PULSE_WIDTH_SIZE MAX_OUTPUTS
#define F_REG_CLKDIV_DIVIDE_BASE     496
#  define CLKDIV_DIVIDE_SIZE MAX_OUTPUTS

// feed register size must be a power of 2.
// event fifo has 3 words per entry.  So one word left unused.
// (1<<8) == 3*85 + 1
#define F_REG_EVNT_LOG_JUNK           600
#define F_REG_EVNT_LOG_BASE           601
#  define EVNT_LOG_SIZE (3*85)
// ... 756

#define RRANGE(REG) (F_REG_ ## REG ## _BASE) ... (F_REG_ ## REG ## _BASE + REG ## _SIZE - 1): \
    idx = offset - F_REG_ ## REG ## _BASE;


int
ospreyEVR_FEEDwrite(int offset, uint32_t value)
{
    int idx;
    if (!evrInfo.baseAddr) return -1;
    switch(offset) {
    case RRANGE(ACTIONS) {
        ospreyEVRSetEventAction(idx, value);
        return 0;
    }
    case RRANGE(OUTPUT_SELECT) {
        ospreyEVRSelectOutputSource(idx, value);
        return 0;
    }
    case RRANGE(PULSE_DELAY) {
        ospreyEVRSetPulseDelay(idx, value);
        return 0;
    }
    case RRANGE(PULSE_WIDTH) {
        ospreyEVRSetPulseWidth(idx, value);
        return 0;
    }
    case RRANGE(CLKDIV_DIVIDE) {
        ospreyEVRSetClkDivider(idx, value);
        return 0;
    }
    case OSPREYEVR_FEED_LIMIT...0xffff: // cause compiler error on overlap
        break;
    }
    return -1;
}

uint32_t
ospreyEVR_FEEDread(int offset)
{
    if (!evrInfo.baseAddr) return -1;
    static uint32_t now_nsec;
    static uint32_t log_sec, log_nsec;

    int idx;
    switch(offset) {
    case F_REG_STATUS:       return ospreyEVRStatus();
    case F_REG_NOW: {
        uint32_t sec=now_nsec=0;
        (void)ospreyEVRGetTime(&sec, &now_nsec);
        return sec;
    }
    case F_REG_NOW+1:
        return now_nsec;
    case F_REG_NOUTPUT:
        return (ospreyEVRStatus() & OSPREY_EVR_STATUS_OUTPUT_COUNT_MASK) >> OSPREY_EVR_STATUS_OUTPUT_COUNT_SHIFT;
    case F_REG_RES_MULT:
        return (ospreyEVRStatus() & OSPREY_EVR_STATUS_SERDES_FACTOR_MASK) >> OSPREY_EVR_STATUS_SERDES_FACTOR_SHIFT;
    case F_REG_EVNT_LOG_JUNK:
        return 0xdeadbeef;
    case RRANGE(EVNT_LOG) {
        switch(idx%3u) {
        case 0:
            return ospreyEVRGetFifoEvent(&log_sec, &log_nsec);
        case 1:
            return log_sec;
        case 2:
            return log_nsec;
        }
        return 0xdeadbeef;
    }
    case RRANGE(ACTIONS) {
        Xil_Out32(evrInfo.baseAddr + REG_OFFSET_ACTION, idx);
        return Xil_In32(evrInfo.baseAddr + REG_OFFSET_ACTION);
    }
    case RRANGE(OUTPUT_SELECT) {
        return evrInfo.source[idx];
    }
    case RRANGE(PULSE_DELAY) {
        return evrInfo.delays[idx];
    }
    case RRANGE(PULSE_WIDTH) {
        return evrInfo.widths[idx];
    }
    case RRANGE(CLKDIV_DIVIDE) {
        return ospreyEVRGetClkDivider(idx);
    }
    case OSPREYEVR_FEED_LIMIT...0xffff: // cause compiler error on overlap
        break;
    }

    return 0;
}
