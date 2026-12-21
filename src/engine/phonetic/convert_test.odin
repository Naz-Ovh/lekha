package phonetic

import "core:strings"
import "core:testing"

@(private)
GOLDEN_TSV :: #load("testdata/avro_golden.tsv", string)

@(test)
test_convert_golden :: proc(t: ^testing.T) {
	out: [1024]byte
	rest := GOLDEN_TSV
	line_count := 0
	for len(rest) > 0 {
		line := rest
		if nl := strings.index_byte(rest, '\n'); nl >= 0 {
			line = rest[:nl]
			rest = rest[nl + 1:]
		} else {
			rest = ""
		}
		line_count += 1
		tab := strings.index_byte(line, '\t')
		if tab < 0 {
			testing.expectf(t, false, "line %d: missing tab in %q", line_count, line)
			continue
		}
		input := line[:tab]
		expected := line[tab + 1:]
		n, ok := convert(input, out[:])
		if !ok {
			testing.expectf(t, false, "line %d: input=%q expected=%q got=ok=false", line_count, input, expected)
			continue
		}
		got := string(out[:n])
		testing.expectf(t, got == expected, "line %d: input=%q expected=%q got=%q", line_count, input, expected, got)
	}
	testing.expect_value(t, line_count, 419)
}

@(test)
test_convert_small_buffer :: proc(t: ^testing.T) {
	out: [1]byte
	n, ok := convert("ami", out[:])
	testing.expect(t, !ok, "expected failure for 1-byte buffer")
	testing.expect_value(t, n, 0)
}
