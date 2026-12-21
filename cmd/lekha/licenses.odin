package main

import "core:fmt"

@(private)
LICENSE_TEXT :: #load("../../LICENSE", string)

@(private)
NOTICE_TEXT :: #load("../../data/NOTICE", string)

@(private)
OKKHOR_LICENSE :: #load("../../data/okkhor/LICENSE.TXT", string)

@(private)
UPODESH_LICENSE :: #load("../../data/upodesh/LICENSE", string)

@(private)
RITI_LICENSE :: #load("../../data/riti/LICENSE", string)

@(private)
print_license_block :: proc(text: string) {
	fmt.print(text)
	if len(text) == 0 || text[len(text) - 1] != '\n' {
		fmt.println()
	}
	fmt.println()
}

@(private)
print_licenses :: proc() {
	print_license_block(LICENSE_TEXT)
	print_license_block(NOTICE_TEXT)
	print_license_block(OKKHOR_LICENSE)
	print_license_block(UPODESH_LICENSE)
	print_license_block(RITI_LICENSE)
}
