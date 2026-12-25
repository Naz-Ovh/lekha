#+build linux

package kwin

import "core:testing"

@(test)
test_panel_layout_horizontal :: proc(t: ^testing.T) {
	words := []string{"ক", "কলম", "বাংলাদেশ", "লেখা"}
	items: [MAX_CANDIDATES]Panel_Item
	count, total_w, total_h := panel_layout(words, 2, false, items[:])

	testing.expect_value(t, count, len(words))
	testing.expect(t, total_w > 0, "total_w must be positive")
	testing.expect(t, total_h > 0, "total_h must be positive")

	for i in 0 ..< count {
		it := items[i]
		testing.expect(t, it.w > 0, "item width must be positive")
		testing.expect(t, it.h > 0, "item height must be positive")
		testing.expect_value(t, it.label, '0' + byte(i))
		testing.expect_value(t, it.y, items[0].y)
		testing.expect_value(t, it.h, items[0].h)
		testing.expect_value(t, it.selected, i == 2)
		if i > 0 {
			prev := items[i - 1]
			testing.expect(t, it.x > prev.x, "horizontal x must be strictly increasing")
			testing.expect(t, it.x + it.w > prev.x + prev.w, "horizontal right edge must be monotonic")
		}
	}
	// Longer Bangla words must yield wider horizontal items.
	testing.expect(t, items[1].w > items[0].w, "wider word must produce wider item")
	testing.expect(t, items[2].w > items[1].w, "longest word must produce widest item")
}

@(test)
test_panel_layout_vertical :: proc(t: ^testing.T) {
	words := []string{"a", "hello", "বাংলা"}
	items: [MAX_CANDIDATES]Panel_Item
	count, total_w, total_h := panel_layout(words, 1, true, items[:])

	testing.expect_value(t, count, len(words))
	testing.expect(t, total_w > 0, "total_w must be positive")
	testing.expect(t, total_h > 0, "total_h must be positive")

	for i in 0 ..< count {
		it := items[i]
		testing.expect(t, it.w > 0, "item width must be positive")
		testing.expect(t, it.h > 0, "item height must be positive")
		testing.expect_value(t, it.label, '0' + byte(i))
		testing.expect_value(t, it.x, items[0].x)
		testing.expect_value(t, it.w, items[0].w)
		testing.expect_value(t, it.h, items[0].h)
		testing.expect_value(t, it.selected, i == 1)
		if i > 0 {
			prev := items[i - 1]
			testing.expect(t, it.y > prev.y, "vertical y must be strictly increasing")
		}
	}
}

@(test)
test_panel_layout_empty :: proc(t: ^testing.T) {
	items: [MAX_CANDIDATES]Panel_Item
	count, total_w, total_h := panel_layout(nil, 0, false, items[:])
	testing.expect_value(t, count, 0)
	testing.expect_value(t, total_w, 0)
	testing.expect_value(t, total_h, 0)

	count, total_w, total_h = panel_layout([]string{}, 0, true, items[:])
	testing.expect_value(t, count, 0)
	testing.expect_value(t, total_w, 0)
	testing.expect_value(t, total_h, 0)
}

@(test)
test_panel_layout_caps_at_ten :: proc(t: ^testing.T) {
	words := []string{
		"w0", "w1", "w2", "w3", "w4", "w5",
		"w6", "w7", "w8", "w9", "w10", "w11",
	}
	items: [MAX_CANDIDATES + 4]Panel_Item
	count, total_w, total_h := panel_layout(words, 9, false, items[:])

	testing.expect_value(t, count, MAX_CANDIDATES)
	testing.expect(t, total_w > 0 && total_h > 0, "capped layout must have positive size")
	for i in 0 ..< count {
		testing.expect_value(t, items[i].label, '0' + byte(i))
		testing.expect_value(t, items[i].selected, i == 9)
	}
}

@(test)
test_panel_layout_measured_selection_bounds :: proc(t: ^testing.T) {
	words := []string{"one", "two"}
	widths := []int{24, 30}
	items: [MAX_CANDIDATES]Panel_Item
	count, total_w, total_h := panel_layout_measured(words, 5, true, widths, 18, items[:])
	testing.expect_value(t, count, 2)
	testing.expect(t, total_w > 0 && total_h > 0, "measured layout must have positive size")
	testing.expect(t, !items[0].selected, "out-of-range selection must not mark item 0")
	testing.expect(t, !items[1].selected, "out-of-range selection must not mark item 1")
	testing.expect_value(t, items[0].w, items[1].w)
	testing.expect_value(t, items[0].h, items[1].h)
}
