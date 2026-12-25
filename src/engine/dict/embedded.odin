package dict

// Single shared copy of the compiled dictionary blob in .rodata.
@(rodata)
EMBEDDED := #load("../../../build/dict.bin")
