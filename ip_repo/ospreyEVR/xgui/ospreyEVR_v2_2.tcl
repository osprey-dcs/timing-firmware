# Definitional proc to organize widgets for parameters.
proc init_gui { IPINST } {
  ipgui::add_param $IPINST -name "Component_Name"
  #Adding Page
  set Page_0 [ipgui::add_page $IPINST -name "Page 0"]
  ipgui::add_param $IPINST -name "C_S_AXI_ADDR_WIDTH" -parent ${Page_0}
  ipgui::add_param $IPINST -name "C_S_AXI_BASEADDR" -parent ${Page_0}
  ipgui::add_param $IPINST -name "C_S_AXI_HIGHADDR" -parent ${Page_0}

  set HARDWARE_OUTPUT_COUNT [ipgui::add_param $IPINST -name "HARDWARE_OUTPUT_COUNT"]
  set_property tooltip {Number of hardware output pins} ${HARDWARE_OUTPUT_COUNT}
  set SERDES_FACTOR [ipgui::add_param $IPINST -name "SERDES_FACTOR" -widget comboBox]
  set_property tooltip {OSERDES Parallel Input Width} ${SERDES_FACTOR}
  ipgui::add_param $IPINST -name "DISTRIBUTED_BUFFER_ADDR_WIDTH"
  ipgui::add_param $IPINST -name "DEBUG"
  set DEBUG_DBUF [ipgui::add_param $IPINST -name "DEBUG_DBUF"]
  set_property tooltip {Add MARK_DEBUG to distributed buffer nets} ${DEBUG_DBUF}
  ipgui::add_param $IPINST -name "EVGCLK_FREQUENCY"
  ipgui::add_param $IPINST -name "ACTION_STROBES_WIDTH"
  set ACTIVE_LOW_MASK [ipgui::add_param $IPINST -name "ACTIVE_LOW_MASK"]
  set_property tooltip {First output is bit 0} ${ACTIVE_LOW_MASK}

}

proc update_PARAM_VALUE.ACTION_STROBES_WIDTH { PARAM_VALUE.ACTION_STROBES_WIDTH } {
	# Procedure called to update ACTION_STROBES_WIDTH when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.ACTION_STROBES_WIDTH { PARAM_VALUE.ACTION_STROBES_WIDTH } {
	# Procedure called to validate ACTION_STROBES_WIDTH
	return true
}

proc update_PARAM_VALUE.ACTIVE_LOW_MASK { PARAM_VALUE.ACTIVE_LOW_MASK } {
	# Procedure called to update ACTIVE_LOW_MASK when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.ACTIVE_LOW_MASK { PARAM_VALUE.ACTIVE_LOW_MASK } {
	# Procedure called to validate ACTIVE_LOW_MASK
	return true
}

proc update_PARAM_VALUE.C_S_AXI_FREQ_HZ { PARAM_VALUE.C_S_AXI_FREQ_HZ } {
	# Procedure called to update C_S_AXI_FREQ_HZ when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.C_S_AXI_FREQ_HZ { PARAM_VALUE.C_S_AXI_FREQ_HZ } {
	# Procedure called to validate C_S_AXI_FREQ_HZ
	return true
}

proc update_PARAM_VALUE.DEBUG { PARAM_VALUE.DEBUG } {
	# Procedure called to update DEBUG when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.DEBUG { PARAM_VALUE.DEBUG } {
	# Procedure called to validate DEBUG
	return true
}

proc update_PARAM_VALUE.DEBUG_DBUF { PARAM_VALUE.DEBUG_DBUF } {
	# Procedure called to update DEBUG_DBUF when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.DEBUG_DBUF { PARAM_VALUE.DEBUG_DBUF } {
	# Procedure called to validate DEBUG_DBUF
	return true
}

proc update_PARAM_VALUE.DISTRIBUTED_BUFFER_ADDR_WIDTH { PARAM_VALUE.DISTRIBUTED_BUFFER_ADDR_WIDTH } {
	# Procedure called to update DISTRIBUTED_BUFFER_ADDR_WIDTH when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.DISTRIBUTED_BUFFER_ADDR_WIDTH { PARAM_VALUE.DISTRIBUTED_BUFFER_ADDR_WIDTH } {
	# Procedure called to validate DISTRIBUTED_BUFFER_ADDR_WIDTH
	return true
}

proc update_PARAM_VALUE.EVGCLK_FREQUENCY { PARAM_VALUE.EVGCLK_FREQUENCY } {
	# Procedure called to update EVGCLK_FREQUENCY when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.EVGCLK_FREQUENCY { PARAM_VALUE.EVGCLK_FREQUENCY } {
	# Procedure called to validate EVGCLK_FREQUENCY
	return true
}

proc update_PARAM_VALUE.HARDWARE_OUTPUT_COUNT { PARAM_VALUE.HARDWARE_OUTPUT_COUNT } {
	# Procedure called to update HARDWARE_OUTPUT_COUNT when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.HARDWARE_OUTPUT_COUNT { PARAM_VALUE.HARDWARE_OUTPUT_COUNT } {
	# Procedure called to validate HARDWARE_OUTPUT_COUNT
	return true
}

proc update_PARAM_VALUE.SERDES_FACTOR { PARAM_VALUE.SERDES_FACTOR } {
	# Procedure called to update SERDES_FACTOR when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.SERDES_FACTOR { PARAM_VALUE.SERDES_FACTOR } {
	# Procedure called to validate SERDES_FACTOR
	return true
}

proc update_PARAM_VALUE.C_S_AXI_DATA_WIDTH { PARAM_VALUE.C_S_AXI_DATA_WIDTH } {
	# Procedure called to update C_S_AXI_DATA_WIDTH when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.C_S_AXI_DATA_WIDTH { PARAM_VALUE.C_S_AXI_DATA_WIDTH } {
	# Procedure called to validate C_S_AXI_DATA_WIDTH
	return true
}

proc update_PARAM_VALUE.C_S_AXI_ADDR_WIDTH { PARAM_VALUE.C_S_AXI_ADDR_WIDTH } {
	# Procedure called to update C_S_AXI_ADDR_WIDTH when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.C_S_AXI_ADDR_WIDTH { PARAM_VALUE.C_S_AXI_ADDR_WIDTH } {
	# Procedure called to validate C_S_AXI_ADDR_WIDTH
	return true
}

proc update_PARAM_VALUE.C_S_AXI_BASEADDR { PARAM_VALUE.C_S_AXI_BASEADDR } {
	# Procedure called to update C_S_AXI_BASEADDR when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.C_S_AXI_BASEADDR { PARAM_VALUE.C_S_AXI_BASEADDR } {
	# Procedure called to validate C_S_AXI_BASEADDR
	return true
}

proc update_PARAM_VALUE.C_S_AXI_HIGHADDR { PARAM_VALUE.C_S_AXI_HIGHADDR } {
	# Procedure called to update C_S_AXI_HIGHADDR when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.C_S_AXI_HIGHADDR { PARAM_VALUE.C_S_AXI_HIGHADDR } {
	# Procedure called to validate C_S_AXI_HIGHADDR
	return true
}


proc update_MODELPARAM_VALUE.C_S_AXI_DATA_WIDTH { MODELPARAM_VALUE.C_S_AXI_DATA_WIDTH PARAM_VALUE.C_S_AXI_DATA_WIDTH } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.C_S_AXI_DATA_WIDTH}] ${MODELPARAM_VALUE.C_S_AXI_DATA_WIDTH}
}

proc update_MODELPARAM_VALUE.C_S_AXI_ADDR_WIDTH { MODELPARAM_VALUE.C_S_AXI_ADDR_WIDTH PARAM_VALUE.C_S_AXI_ADDR_WIDTH } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.C_S_AXI_ADDR_WIDTH}] ${MODELPARAM_VALUE.C_S_AXI_ADDR_WIDTH}
}

proc update_MODELPARAM_VALUE.DISTRIBUTED_BUFFER_ADDR_WIDTH { MODELPARAM_VALUE.DISTRIBUTED_BUFFER_ADDR_WIDTH PARAM_VALUE.DISTRIBUTED_BUFFER_ADDR_WIDTH } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.DISTRIBUTED_BUFFER_ADDR_WIDTH}] ${MODELPARAM_VALUE.DISTRIBUTED_BUFFER_ADDR_WIDTH}
}

proc update_MODELPARAM_VALUE.DEBUG { MODELPARAM_VALUE.DEBUG PARAM_VALUE.DEBUG } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.DEBUG}] ${MODELPARAM_VALUE.DEBUG}
}

proc update_MODELPARAM_VALUE.ACTION_STROBES_WIDTH { MODELPARAM_VALUE.ACTION_STROBES_WIDTH PARAM_VALUE.ACTION_STROBES_WIDTH } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.ACTION_STROBES_WIDTH}] ${MODELPARAM_VALUE.ACTION_STROBES_WIDTH}
}

proc update_MODELPARAM_VALUE.HARDWARE_OUTPUT_COUNT { MODELPARAM_VALUE.HARDWARE_OUTPUT_COUNT PARAM_VALUE.HARDWARE_OUTPUT_COUNT } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.HARDWARE_OUTPUT_COUNT}] ${MODELPARAM_VALUE.HARDWARE_OUTPUT_COUNT}
}

proc update_MODELPARAM_VALUE.SERDES_FACTOR { MODELPARAM_VALUE.SERDES_FACTOR PARAM_VALUE.SERDES_FACTOR } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.SERDES_FACTOR}] ${MODELPARAM_VALUE.SERDES_FACTOR}
}

proc update_MODELPARAM_VALUE.DEBUG_DBUF { MODELPARAM_VALUE.DEBUG_DBUF PARAM_VALUE.DEBUG_DBUF } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.DEBUG_DBUF}] ${MODELPARAM_VALUE.DEBUG_DBUF}
}

proc update_MODELPARAM_VALUE.EVGCLK_FREQUENCY { MODELPARAM_VALUE.EVGCLK_FREQUENCY PARAM_VALUE.EVGCLK_FREQUENCY } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.EVGCLK_FREQUENCY}] ${MODELPARAM_VALUE.EVGCLK_FREQUENCY}
}

proc update_MODELPARAM_VALUE.C_S_AXI_FREQ_HZ { MODELPARAM_VALUE.C_S_AXI_FREQ_HZ PARAM_VALUE.C_S_AXI_FREQ_HZ } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.C_S_AXI_FREQ_HZ}] ${MODELPARAM_VALUE.C_S_AXI_FREQ_HZ}
}

proc update_MODELPARAM_VALUE.ACTIVE_LOW_MASK { MODELPARAM_VALUE.ACTIVE_LOW_MASK PARAM_VALUE.ACTIVE_LOW_MASK } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.ACTIVE_LOW_MASK}] ${MODELPARAM_VALUE.ACTIVE_LOW_MASK}
}

