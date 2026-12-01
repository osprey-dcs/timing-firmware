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

#ifndef _OSPREYEVR_H_
#define _OSPREYEVR_H_

/*
 * Basic MRF-compatible event receiver
 */

#include <stdint.h>
#include <xparameters.h>

#define OSPREY_EVR_STATUS_DBUF_ADDR_WIDTH_MASK  0x3C00
#define OSPREY_EVR_STATUS_DBUF_ADDR_WIDTH_SHIFT 14
#define OSPREY_EVR_STATUS_ACTIVE_LOW_OUTPUTS    0x2000
#define OSPREY_EVR_STATUS_SERDES_FACTOR_MASK    0x1E00
#define OSPREY_EVR_STATUS_SERDES_FACTOR_SHIFT   9
#define OSPREY_EVR_STATUS_OUTPUT_COUNT_MASK     0x1F0
#define OSPREY_EVR_STATUS_OUTPUT_COUNT_SHIFT    4
#define OSPREY_EVR_STATUS_FIFO_OVERFLOW         0x08
#define OSPREY_EVR_STATUS_FIFO_PENDING          0x04
#define OSPREY_EVR_STATUS_TIMESTAMP_VALID       0x02
#define OSPREY_EVR_STATUS_LINK_UP               0x01

#define OSPREY_EVR_DBUF_CSR_ACKNOWLEDGE         0x80000000
#define OSPREY_EVR_DBUF_STATUS_RX_DONE          0x80000
#define OSPREY_EVR_DBUF_STATUS_RX_OVERRUN       0x40000
#define OSPREY_EVR_DBUF_STATUS_RX_OVERFLOW      0x20000
#define OSPREY_EVR_DBUF_STATUS_RX_ERROR         0x10000
#define OSPREY_EVR_DBUF_STATUS_COUNT_MASK       0xFFFF

#define OSPREY_EVR_ACTION_INTERRUPT         (1u<<(XPAR_OSPREYEVR_ACTION_STROBES_WIDTH+0))
#define OSPREY_EVR_ACTION_WRITE_FIFO        (1u<<(XPAR_OSPREYEVR_ACTION_STROBES_WIDTH+1))

// see SRCSEL_* in ospreyEVRoutputDriver.v
typedef enum {
    ospreyEVROutput0=0,     //!< Force low
    //! Connect to delay generator.
    //! Mapped action starts delay+width program
    ospreyEVROutputPulse=1,
    //ospreyEVROutputLatch=2,
    ospreyEVROutputDBus=3,  //!< Connect to associated DBus bit (outputs 0-7 only)
    //ospreyEVROutputExt=4,
    //ospreyEVROutputClkDiv=5, // internal code for clock divider.  Handled through Clk
    //! Division from frame clock.  Uses ClkDivider.
    //! divide by 1 only possible if core built with SERDES_FACTOR > 1 .
    ospreyEVROutputClk=6,
    ospreyEVROutput1=7,     //!< Force high
} ospreyEVROutputSource;

/** Initialize core
 * @param baseAddress Core AXI address.
 *        eg. XPAR_OSPREYEVR_S_AXI_BASEADDR
 * @return 0 on success, negative on error.
 */
int ospreyEVRInit(uint32_t baseAddress);
//! Returns the value of XPAR_OSPREYEVR_HARDWARE_OUTPUT_COUNT
unsigned ospreyEVRNumOutputs(void);
/** Adjust mapping between physical and logical outputs
 * @param logical index between 0 and number of outputs-1
 * @param physical same
 * @return 0 on success, negative on error.
 *
 * Allows apparent order of outputs to be adjusted.
 * Default mapping is sequential logical to physical.
 * Caller must ensure a 1-to-1 mapping between physical and logical!
 */
int ospreyEVRRemapOutput(unsigned logical, unsigned physical);
//! Query core status.  Returns -1 or a bit mask of OSPREY_EVR_STATUS_*
int ospreyEVRStatus(void);
/** Set action mask for event code
 * @param event 0-255
 * @param action A bit mask of actions.  cf. OSPREY_EVR_ACTION_*
 * @return 0 on success, negative on error.
 *
 * The first N bits control the triggering of the associated logical output
 * pulse generator.
 * The OSPREY_EVR_ACTION_* bits have special functions.
 */
int ospreyEVRSetEventAction(int event, uint32_t action);
/** Select source for logical output
 * @param logical Logical output index
 * @param source ospreyEVROutputSource
 * @return 0 on success, negative on error.
 */
int ospreyEVRSelectOutputSource(int logical, ospreyEVROutputSource source);
/** Setup pulse generator delay
 * @param logical Logical output index
 * @param delay Delay is fraction ticks
 * @return 0 on success, negative on error.
 *
 * Delay is is units of fractional frame clock ticks.
 * The fraction is determined by XPAR_OSPREYEVR_SERDES_FACTOR.
 * eg. A 125MHz frame clock, and SERDES_FACTOR=2, gives 8ns / 2 = 4ns per tick
 */
int ospreyEVRSetPulseDelay(int logical, uint32_t delay);
/** Setup pulse generator width
 * @param logical Logical output index
 * @param delay Delay is fraction ticks.  See ospreyEVRSetPulseDelay
 * @return 0 on success, negative on error.
 */
int ospreyEVRSetPulseWidth(int logical, uint32_t width);
/** Set divider for ospreyEVROutputClk
 * @param logical Logical output index
 * @param div 1 -> 65536
 * @return 0 on success, negative on error.
 *
 * Set division factor when output source is ospreyEVROutputClk.
 * div==0 is treated as 1.  div greater than 65536 is clipped.
 */
int ospreyEVRSetClkDivider(int logical, uint32_t div);
/** Read back divider for ospreyEVROutputClk
 * @param logical Logical output index
 * @return -1 on error, or 0 -> 65535
 */
int ospreyEVRGetClkDivider(int logical);
//! Fetch current timestamp.
//! Combines most recently received seconds value, typically POSIX epoch,
//! and a sub-seconds count at the frame clock rate.
int ospreyEVRGetTime(uint32_t *seconds, uint32_t *ticks);
/** Pop the head from the FIFO event queue.
 * @return 0 if empty.
 *         Or an event code 1-255, then sections and ticks are updated.
 *
 * Events for which the OSPREY_EVR_ACTION_WRITE_FIFO action bit has been set
 * will be added to the FIFO.
 */
int ospreyEVRGetFifoEvent(uint32_t *seconds, uint32_t *ticks);

/** Fetch pointer to Distributed Buffer memory
 *
 * Return value is pointer to base of buffer
 */
volatile void *ospreyEVRDbuf(void);

/** Return distributed buffer capacity (bytes)
 */
int ospreyEVRDbufCapacity(void);

/** Are distributed buffer packet contents valid?
 */
int ospreyEVRDbufValid(void);

/** Distributed buffer packet reception fault?
 */
int ospreyEVRDbufFault(void);

/** Acknowledge distributed buffer reception and/or clear fault
 */
void ospreyEVRDbufAcknowledge(void);

#define OSPREYEVR_FEED_LIMIT 900
int ospreyEVR_FEEDwrite(int offset, uint32_t value);
uint32_t ospreyEVR_FEEDread(int offset);

#endif /* _OSPREYEVR_H_ */
