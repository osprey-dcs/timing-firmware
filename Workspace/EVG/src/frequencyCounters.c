/* SPDX-License-Identifier: BSD-3-Clause
 * Copyright Osprey DCS 2026
 */

#include <xparameters.h>

#include "gpio.h"
#include "frequencyCounters.h"
#include "mgtClkSwitch.h"
#include "util.h"

static
uint32_t lastMGTFreq[8];

// index in monClks[] to EVG.v
static const uint32_t MGT0idx= 1;
static const uint32_t MGT3idx = 4;

static
uint8_t curMuxIdx;

void frequencyCountersInit()
{
    // we will switch through MGTCLK3 to monitor alternate MGT ref. clock source
    mgtClkSwitchConnectOutputToInput(MGT_CLK_SWITCH_OUTPUT_MGTCLK3,
                                     curMuxIdx = MGT_CLK_SWITCH_INPUT_FPGA_REF_CLK0);
}

void frequencyCountersCrank()
{
    GPIO_WRITE(GPIO_IDX_FREQUENCY_CSR, MGT3idx);
    uint32_t count = GPIO_READ(GPIO_IDX_FREQUENCY_COUNTERS);

    if(count & 0x80000000)
        return; // invalid/sampling incomplete

    lastMGTFreq[curMuxIdx] = count;

    // blank counter while changing
    GPIO_WRITE(GPIO_IDX_FREQUENCY_CSR, MGT3idx | 0x80000000);

    curMuxIdx = (curMuxIdx+1)&0x7;

    mgtClkSwitchConnectOutputToInput(MGT_CLK_SWITCH_OUTPUT_MGTCLK3,
                                     curMuxIdx);

    // resume counting
    GPIO_WRITE(GPIO_IDX_FREQUENCY_CSR, MGT3idx);

}

uint32_t frequencyCountersRead(uint32_t address)
{
    switch(address) {
    case 0 ... NELEM(lastMGTFreq)-1:
        return lastMGTFreq[address];
    case 8:
        GPIO_WRITE(GPIO_IDX_FREQUENCY_CSR, MGT0idx);
        return GPIO_READ(GPIO_IDX_FREQUENCY_COUNTERS);

    case FREQUENCYCOUNTERS_SIZE ... 0xff: break; // trigger compile error if _SIZE is too small
    }

    return 0x2bad4f00;
}
