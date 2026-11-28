# propagation of BD interface properties to verilog module parameters

proc init { cellpath otherInfo } {
    set cell_handle [get_bd_cells $cellpath]
    # disable parameters on GUI
    bd::mark_propagate_only $cell_handle [list C_S_AXI_FREQ_HZ C_S_AXI_ADDR_WIDTH C_S_AXI_DATA_WIDTH]
}

proc propagate {cellpath otherInfo } {
    set cell_handle [get_bd_cells $cellpath]
    set src [get_bd_intf_pins $cellpath/S_AXI]

    # copy values from BD interface properties into parameters
    set_property CONFIG.C_S_AXI_FREQ_HZ    [get_property CONFIG.FREQ_HZ    $src] $cell_handle
    set_property CONFIG.C_S_AXI_ADDR_WIDTH [get_property CONFIG.ADDR_WIDTH $src] $cell_handle
    set_property CONFIG.C_S_AXI_DATA_WIDTH [get_property CONFIG.DATA_WIDTH $src] $cell_handle
}
