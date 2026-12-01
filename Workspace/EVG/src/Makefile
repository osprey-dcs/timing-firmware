BEDROCK = ../bedrock
VERILOG_HEADER = ../../../EVG.srcs/sources_1/hdl/gpio.v
# based on state after XSCT "platform create ..."
XPLATFORM = ../../EVG_platform
XPLATFORM_HW = $(XPLATFORM)/hw/drivers
EVG_DRIVER_DATA = $(XPLATFORM_HW)/ospreyEVG_v1_0/data
EVR_DRIVER_DATA = $(XPLATFORM_HW)/ospreyEVR_v1_0/data
HEADERS = $(XPLATFORM)/microblaze_0/standalone_domain/bsp/microblaze_0/include

all: softwareBuildDate.h verilogHeader JSONrom.h
all: Design-Report.h

verilogHeader: $(VERILOG_HEADER)

JSONrom.h: create_JSON_ROM.py \
           $(EVG_DRIVER_DATA)/ospreyEVG.py \
           $(EVR_DRIVER_DATA)/ospreyEVR.py
	PYTHONPATH="$(EVG_DRIVER_DATA):$(EVR_DRIVER_DATA):$(PYTHONPATH)" \
		python3 create_JSON_ROM.py $(HEADERS)/xparameters.h LEEP.json
	python3 "$(BEDROCK)/build_rom.py" -d "Osprey EVx" -j LEEP.json -c JSONrom.h

Design-Report.h: Design-Report.txt si5394Program.py Makefile
	python3 si5394Program.py $< $@

softwareBuildDate.h: clockAdjust.c \
                     clockAdjust.h \
                     console.c \
                     console.h \
                     epics.c \
                     epics.h \
                     eyescan.c \
                     eyescan.h \
                     ffs.c \
                     ffs.h \
                     gpio.h \
                     iicFPGA.c \
                     iicFPGA.h \
                     ioSelect.c \
                     ioSelect.h \
                     localPPS.c \
                     localPPS.h \
                     main.c \
                     mgt.c \
                     mgt.h \
                     mgtClkSwitch.c \
                     mgtClkSwitch.h \
                     mmcMailbox.c \
                     mmcMailbox.h \
                     mps.c \
                     mps.h \
                     ospreyRFIN.c \
                     ospreyRFIN.h \
                     ospreyTRGOUT.c \
                     ospreyTRGOUT.h \
                     platform.c \
                     platform.h \
                     si570.c \
                     si570.h \
                     systemParameters.c \
                     systemParameters.h \
                     tftp.c \
                     tftp.h \
                     util.c \
                     util.h \
                     xadc.c \
                     xadc.h \
                     JSONrom.h
	sh setSoftwareBuildDate.sh >softwareBuildDate.h

$(VERILOG_HEADER): config.h gpio.h
	echo "UPDATING VERILOG HEADER -- FIRMWARE MUST BE REBUILT!"
	sh createVerilogHeader.sh "$(VERILOG_HEADER)"

clean:
	rm -rf LEEP.json JSONrom.h

.PHONY: all clean
.PHONY: verilogHeader
