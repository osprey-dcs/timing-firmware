# Osprey EVR

Vivado block design component and driver providing a basic MRF-compatible event receiver.
If configured to omit the optional fine resolution for output pulse delays and widths (`SERDES_FACTOR`)
no vendor-specific IP is used so the firmware is portable to any platform providing the required
high-speed serial transceivers.

Features:

* Timestamp reception
* Distibuted buffer reception
* Drive a set of output pins through ODDR or OSERDES blocks for sub-tick resolution.
* 32-bit programmable delay generator for each output.
* 16-bit clock divider for each output.
* Mapping cross-point allows any event code to trigger any action.
* HW to SW event reception FIFO.
* Integration with LEEP remote register access network protocol

## Firmware

```
ospreyEVR_v1_0 #(
    .DISTRIBUTED_BUFFER_ADDR_WIDTH(11),
    .HARDWARE_OUTPUT_COUNT(24),
    .SERDES_FACTOR(2),
    .ACTIVE_LOW_MASK(24'h0),
    .ACTION_STROBES_WIDTH(24)
) dut(
    .evrClk(evrClk),
    .evrBitClk(evrBitClk),
    .evrLinkUp(evrLinkUp),
    .evrRxChars(evrRxChars),
    .evrRxCharIsK(evrRxCharIsK),
    .evrHardwareOutputs(hwOutputs),
    .hwDriverIn_a(hwInputs),
    .evrPPSstrobe(),
    .evrPPSmarker(),
    .evrActionStrobes(evrActionStrobes),
    .evrDistributedBus(),
    .evrTimestampValid(),
    .evrTimestamp(),
    .sysTimestamp(),
    .s_axi_aclk(ACLK),
    ... AXI4LITE signals omitted
);
```

## Software

A return value of 0 indicates success and a return value of -1 indicates
failure or all routines unless mentioned otherwise.

An application must initialize the the hardware interface before calling any of the other routines.
Initialization is performed by invoking:

```c
int ospreyEVRInit(uint32_t baseAddress);
```

See documentation comments in `ospreyEVR.h` for further details.

The return value is 0 if registration succeeded and -1 otherwise.
If the block design component name is ospreyEVR the memory-mapped I/O base
address to pass as the argument will be defined in the board support
`xparameters.h` file as `XPAR_OSPREYEVR_S_AXI_BASEADDR`.

### Time of Day 

The time of day can be read by invoking:

```c
int ospreyEVRGetTime(uint32_t *seconds, uint32_t *ticks);
```

### Event Actions 

The action(s) to take on the arrival of an event are set by the
following routine.

```c
int ospreyEVRSetEventAction(int event, int action);
```

### Hardware Outputs

Hardware outputs are configured using the following routines.
Beginning with `ospreyEVRSelectOutputSource()`.

An output pulse generator delay and width is configured with
`ospreyEVRSetPulseDelay()` and `ospreyEVRSetPulseWidth()`.

### Event Monitoring 

Events with the `OSPREY_EVR_ACTION_WRITE_FIFO` action bit set
will be included in a FIFO.
Call `ospreyEVRGetFifoEvent()` to pop the head entry from this FIFO.

### Distributed Buffer 

The functions:

```c
volatile void *ospreyEVRDbuf(void);
int ospreyEVRDbufCapacity(void);
```

return a pointer to, and the capacity of, the event receiver distributed
buffer memory, respectively.  These routines need be called only once
since the buffer location and size does not change.  The contents of
this memory are valid when

```c
int ospreyEVRDbufValid(void);
```

returns a non-zero value.  The value returned is the number of bytes
received from the event generator.

Packet reception errors are reported by

```c
int ospreyEVRDbufFault(void);
```

The bits in the returned value are:

-   `OSPREY_EVR_DBUF_STATUS_RX_OVERRUN` -- A packet has arrived (and been
    ignored) before the previous one has been acknowledged.
-   `OSPREY_EVR_DBUF_STATUS_RX_OVERFLOW` -- A packet larger then the
    distributed buffer memory capacity has arrived.
-   `OSPREY_EVR_DBUF_STATUS_RX_ERROR` -- A packet with a bad checksum has
    arrived.

A call to

```c
void ospreyEVRDbufAcknowledge(void);
```

clears a fault condition or acknowledges reception of the distributed
buffer packet.  The distributed buffer memory contents should not be
accessed until ospreyEVRDbufValid() again returns a non-zero value.



### FEED Support

The FEED JSON file fragment for the event generator I/O is produced by
the `ospreyEVR.py` script included with the driver.
This script can be invoked from the command line or from another python script as:

```py
import ospreyEVR
ospreyEVR.ospreyEVR_emitJSON(EVR_REG_BASE=1100000, hwOutputCount=8)
```

The functions described below are wrappers around the functions
mentioned in the previous section to simplify their use in a FEED driver
environment.

```
#define OSPREYEVR_FEED_LIMIT ...
int ospreyEVR_FEEDwrite(int offset, uint32_t value);
uint32_t ospreyEVR_FEEDread(int offset);
```


## EPICS

See: https://github.com/osprey-dcs/timing-ioc/
