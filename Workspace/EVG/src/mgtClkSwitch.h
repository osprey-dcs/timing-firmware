/*
 * MIT License
 *
 * Copyright (c) 2022 Osprey DCS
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
 * MGT clock crosspoint switch (ADN4600)
 */
#ifndef _MGTCLKSWITCH_H_
#define _MGTCLKSWITCH_H_

typedef enum {
    MGT_CLK_SWITCH_INPUT_EXT0_CLK       =0,
    MGT_CLK_SWITCH_INPUT_EXT1_CLK       =1,
    MGT_CLK_SWITCH_INPUT_FPGA_REF_CLK0  =2,
    MGT_CLK_SWITCH_INPUT_SI570_CLK      =3,
    MGT_CLK_SWITCH_INPUT_FMC1_GBTCLK0   =4,
    MGT_CLK_SWITCH_INPUT_FMC1_GBTCLK1   =5,
    MGT_CLK_SWITCH_INPUT_FMC2_GBTCLK0   =6,
    MGT_CLK_SWITCH_INPUT_FMC2_GBTCLK1   =7,
    MGT_CLK_SWITCH_INPUT_DISABLE_OUTPUT =8,
} MGT_CLK_SWITCH_INPUT;

typedef enum {
    MGT_CLK_SWITCH_OUTPUT_MGTCLK0  =0,
    MGT_CLK_SWITCH_OUTPUT_MGTCLK1  =1,
    MGT_CLK_SWITCH_OUTPUT_EXTERNAL =2,
    MGT_CLK_SWITCH_OUTPUT_MGTCLK2  =4,
    MGT_CLK_SWITCH_OUTPUT_MGTCLK3  =5,
} MGT_CLK_SWITCH_OUTPUT;

void mgtClkSwitchInit(void);
void mgtClkSwitchConnectOutputToInput(MGT_CLK_SWITCH_OUTPUT outputIndex, MGT_CLK_SWITCH_INPUT inputIndex);
void mgtClkSwitchShow(void);

/// valid after mgtClkSwitchInit()
MGT_CLK_SWITCH_INPUT getMgtClkSwitch0(void);
void setMgtClkSwitch0(MGT_CLK_SWITCH_INPUT inputClkIndex);

#endif /* _MGTCLKSWITCH_H_ */
