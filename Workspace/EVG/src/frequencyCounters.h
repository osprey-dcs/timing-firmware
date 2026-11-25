/* SPDX-License-Identifier: BSD-3-Clause
 * Copyright Osprey DCS 2026
 */
#ifndef FREQUENCYCOUNTERS_H
#define FREQUENCYCOUNTERS_H

#include <stdint.h>

void frequencyCountersInit(void);
void frequencyCountersCrank(void);

#define FREQUENCYCOUNTERS_SIZE 10
uint32_t frequencyCountersRead(uint32_t address);

#endif // FREQUENCYCOUNTERS_H
