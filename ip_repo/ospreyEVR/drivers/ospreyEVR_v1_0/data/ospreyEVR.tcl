

proc generate {drv_handle} {
    # emit entries for first instance
    #  #define XPAR_OSPREYEVR_ABC
    ::hsi::utils::define_include_file $drv_handle "xparameters.h" "ospreyEVR" "NUM_INSTANCES" \
     "DEVICE_ID"  "C_S_AXI_BASEADDR" "C_S_AXI_HIGHADDR" \
     "DISTRIBUTED_BUFFER_ADDR_WIDTH" "HARDWARE_OUTPUT_COUNT" "SERDES_FACTOR" "ACTION_STROBES_WIDTH" \
     "ACTIVE_LOW_MASK"

    # emit entries for each instance
    #  #define XPAR_OSPREYEVR_#_ABC
    ::hsi::utils::define_canonical_xpars $drv_handle "xparameters.h" "ospreyEVR" \
     "DEVICE_ID"  "C_S_AXI_BASEADDR" "C_S_AXI_HIGHADDR" \
     "DISTRIBUTED_BUFFER_ADDR_WIDTH" "HARDWARE_OUTPUT_COUNT" "SERDES_FACTOR" "ACTION_STROBES_WIDTH" \
     "ACTIVE_LOW_MASK"
}
