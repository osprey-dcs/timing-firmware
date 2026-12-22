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
#ifndef _MGT_H_
#define _MGT_H_

#include <stdint.h>

#define MGT_LOOPBACK_NONE       0
#define MGT_LOOPBACK_NEAR_PCS   1
#define MGT_LOOPBACK_NEAR_PMA   2
#define MGT_LOOPBACK_FAR_PMA    4
#define MGT_LOOPBACK_FAR_PCS    6

void mgtInit(void);
void mgtReset(void);
void mgtCrank(void);
void mgtShowStatus(void);
#define MGTMON_SIZE 16
uint32_t mgtFetchSysmon(unsigned index);
void mgtSetActiveRx(uint32_t active);
void mgtSetActiveTx(uint32_t active);
void mgtSetLoopback(int mgtIndex, int loopback);

void mgtDRPwrite(int mgtIndex, int drpAddress, int value);
int mgtDRPread(int mgtIndex, int drpAddress);

int mgtDmonRead(int mgtIndex);

#endif /* _MGT_H_ */
