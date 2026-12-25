#+build linux

// KWin candidate panel layout and zwp_input_panel_surface_v1 rendering.
package kwin

import "core:fmt"
import "core:unicode/utf8"
import "lekha:engine/search"
import "onaz:gfx/canvas"
import "onaz:gfx/text"
import "onaz:platform/linux/wayland"

WL_COMPOSITOR_REQUEST_CREATE_SURFACE :: u16(0)
WL_SURFACE_REQUEST_DESTROY :: u16(0)
WL_SURFACE_REQUEST_ATTACH :: u16(1)
WL_SURFACE_REQUEST_DAMAGE :: u16(2)
WL_SURFACE_REQUEST_COMMIT :: u16(6)

PANEL_FONT_PX :: 16
PANEL_PAD :: 8
PANEL_ITEM_PAD_Y :: 4
PANEL_ITEM_GAP :: 6
PANEL_LABEL_GAP :: 6
PANEL_EST_CHAR_W :: 10
PANEL_CORNER_RADIUS :: 6
PANEL_ITEM_RADIUS :: 4

// Panel_Item describes the pixel rectangle and display metadata of one candidate row or chip.
Panel_Item :: struct {
	x, y, w, h: int,
	label:      byte, // '0'..'9'
	selected:   bool,
}

// Panel owns the overlay wl_surface, double-buffered shm pool, and lazy text engine.
Panel :: struct {
	surface_id:         u32,
	panel_surface_id:   u32,
	shm:                Shm_Pool,
	text:               text.Engine,
	text_loaded:        bool,
	text_failed:        bool,
	unavailable_logged: bool,
	visible:            bool,
	has_drawn:          bool,
	last_vertical:      bool,
}

// panel_layout_measured computes item rectangles from pre-measured content widths.
panel_layout_measured :: proc(
	words: []string,
	selected: int,
	vertical: bool,
	item_widths: []int,
	line_height: int,
	out: []Panel_Item,
) -> (
	count: int,
	total_w: int,
	total_h: int,
) {
	count = min(len(words), MAX_CANDIDATES, len(item_widths), len(out))
	if count <= 0 {
		return 0, 0, 0
	}
	content_h := max(line_height, PANEL_FONT_PX)
	item_h := content_h + 2 * PANEL_ITEM_PAD_Y

	if vertical {
		max_w := 0
		for i in 0 ..< count {
			w := max(item_widths[i], 0) + 2 * PANEL_PAD
			if w > max_w {
				max_w = w
			}
		}
		cur_y := PANEL_PAD
		for i in 0 ..< count {
			out[i] = Panel_Item{
				x        = PANEL_PAD,
				y        = cur_y,
				w        = max_w,
				h        = item_h,
				label    = '0' + byte(i),
				selected = i == selected,
			}
			cur_y += item_h + PANEL_ITEM_GAP
		}
		total_w = max_w + 2 * PANEL_PAD
		total_h = cur_y - PANEL_ITEM_GAP + PANEL_PAD
		return count, total_w, total_h
	}

	cur_x := PANEL_PAD
	for i in 0 ..< count {
		item_w := max(item_widths[i], 0) + 2 * PANEL_PAD
		out[i] = Panel_Item{
			x        = cur_x,
			y        = PANEL_PAD,
			w        = item_w,
			h        = item_h,
			label    = '0' + byte(i),
			selected = i == selected,
		}
		cur_x += item_w + PANEL_ITEM_GAP
	}
	total_w = cur_x - PANEL_ITEM_GAP + PANEL_PAD
	total_h = item_h + 2 * PANEL_PAD
	return count, total_w, total_h
}

// panel_layout computes candidate rectangles using estimated glyph widths without Wayland.
panel_layout :: proc(
	words: []string,
	selected: int,
	vertical: bool,
	out: []Panel_Item,
) -> (
	count: int,
	total_w: int,
	total_h: int,
) {
	n := min(len(words), MAX_CANDIDATES, len(out))
	if n <= 0 {
		return 0, 0, 0
	}
	widths: [MAX_CANDIDATES]int
	for i in 0 ..< n {
		runes := utf8.rune_count_in_string(words[i])
		// Reserve width for the label digit, gap, and estimated word runes.
		widths[i] = PANEL_EST_CHAR_W + PANEL_LABEL_GAP + runes * PANEL_EST_CHAR_W
	}
	return panel_layout_measured(words[:n], selected, vertical, widths[:n], PANEL_FONT_PX, out)
}

// panel_update renders and commits the candidate panel if candidates or orientation changed.
panel_update :: proc(s: ^State) {
	if s == nil || !s.conn.open {
		return
	}
	if s.cand_count <= 0 {
		panel_hide(s)
		return
	}
	vertical := s.cfg.orientation == .Vertical
	if !s.cands_dirty && s.panel.has_drawn && s.panel.visible && s.panel.last_vertical == vertical {
		return
	}
	if !panel_init_surface(s) || !panel_ensure_text(&s.panel) {
		return
	}

	count := min(s.cand_count, MAX_CANDIDATES)
	words := s.cand_views[:count]
	label_bufs: [MAX_CANDIDATES][1]byte
	label_ws: [MAX_CANDIDATES]int
	item_ws: [MAX_CANDIDATES]int
	for i in 0 ..< count {
		label_bufs[i][0] = '0' + byte(i)
		label_str := string(label_bufs[i][:])
		lw, lerr := text.measure(&s.panel.text, label_str)
		if lerr != nil {
			lw = PANEL_EST_CHAR_W
		}
		ww, werr := text.measure(&s.panel.text, words[i])
		if werr != nil {
			ww = i32(utf8.rune_count_in_string(words[i]) * PANEL_EST_CHAR_W)
		}
		label_ws[i] = int(max(lw, 0))
		item_ws[i] = label_ws[i] + PANEL_LABEL_GAP + int(max(ww, 0))
	}

	ascent, _, line_h := text.metrics(&s.panel.text)
	if line_h <= 0 {
		line_h = PANEL_FONT_PX
		ascent = PANEL_FONT_PX - 3
	}

	items: [MAX_CANDIDATES]Panel_Item
	layout_n, total_w, total_h := panel_layout_measured(
		words,
		s.cand_selected,
		vertical,
		item_ws[:count],
		int(line_h),
		items[:],
	)
	if layout_n <= 0 || total_w <= 0 || total_h <= 0 {
		panel_hide(s)
		return
	}

	if !shm_resize(&s.conn, s.shm_id, &s.panel.shm, i32(total_w), i32(total_h)) {
		return
	}
	slot, pixels, acquired := shm_acquire_slot(&s.panel.shm)
	if !acquired {
		// Keep cands_dirty set so wl_buffer.release retries this frame.
		return
	}

	panel_draw(
		&s.panel,
		pixels,
		i32(total_w),
		i32(total_h),
		items[:layout_n],
		words[:layout_n],
		label_bufs[:layout_n],
		label_ws[:layout_n],
		ascent,
		line_h,
	)
	if !panel_commit_buffer(s, s.panel.shm.buffer_ids[slot], i32(total_w), i32(total_h)) {
		return
	}
	shm_mark_busy(&s.panel.shm, slot)
	s.panel.visible = true
	s.panel.has_drawn = true
	s.panel.last_vertical = vertical
	s.cands_dirty = false
}

// panel_hide attaches a null buffer to hide the overlay panel when candidates are empty.
panel_hide :: proc(s: ^State) {
	if s == nil {
		return
	}
	s.cands_dirty = false
	if !s.panel.visible || s.panel.surface_id == 0 || !s.conn.open {
		return
	}
	m: wayland.Message
	wayland.message_begin(&m, s.panel.surface_id, WL_SURFACE_REQUEST_ATTACH)
	wayland.put_object(&m, 0)
	wayland.put_int(&m, 0)
	wayland.put_int(&m, 0)
	if err := wayland.send(&s.conn, &m); err != nil {
		fmt.eprintfln("kwin: panel null attach failed: %v", err)
		return
	}
	send_empty_request(s, s.panel.surface_id, WL_SURFACE_REQUEST_COMMIT, "panel wl_surface.commit")
	s.panel.visible = false
}

// panel_handle_event routes wl_buffer.release events and retries deferred draws.
panel_handle_event :: proc(s: ^State, ev: ^wayland.Event) -> bool {
	matched, released := shm_handle_event(&s.panel.shm, ev)
	if released && s.cands_dirty && s.cand_count > 0 {
		panel_update(s)
	}
	return matched
}

// panel_destroy releases the shm pool, wl_surface, and loaded text engine.
panel_destroy :: proc(s: ^State) {
	if s == nil {
		return
	}
	shm_destroy(&s.conn, &s.panel.shm)
	if s.panel.surface_id != 0 && s.conn.open {
		send_empty_request(s, s.panel.surface_id, WL_SURFACE_REQUEST_DESTROY, "panel wl_surface.destroy")
	}
	if s.panel.text_loaded {
		text.unload(&s.panel.text)
	}
	s.panel = {}
}

@(private, require_results)
panel_init_surface :: proc(s: ^State) -> bool {
	if s.panel.panel_surface_id != 0 && s.panel.surface_id != 0 {
		return true
	}
	if s.compositor_id == 0 || s.shm_id == 0 || s.input_panel_id == 0 {
		if !s.panel.unavailable_logged {
			s.panel.unavailable_logged = true
			fmt.eprintln("kwin: compositor missing wl_compositor, wl_shm, or zwp_input_panel_v1; candidate panel disabled")
		}
		return false
	}

	surface_id, serr := wayland.new_id(&s.conn)
	if serr != nil {
		fmt.eprintfln("kwin: new_id for panel wl_surface failed: %v", serr)
		return false
	}
	m: wayland.Message
	wayland.message_begin(&m, s.compositor_id, WL_COMPOSITOR_REQUEST_CREATE_SURFACE)
	wayland.put_new_id(&m, surface_id)
	if err := wayland.send(&s.conn, &m); err != nil {
		fmt.eprintfln("kwin: wl_compositor.create_surface failed: %v", err)
		return false
	}
	s.panel.surface_id = surface_id

	panel_id, perr := wayland.new_id(&s.conn)
	if perr != nil {
		fmt.eprintfln("kwin: new_id for zwp_input_panel_surface_v1 failed: %v", perr)
		send_empty_request(s, s.panel.surface_id, WL_SURFACE_REQUEST_DESTROY, "panel wl_surface.destroy")
		s.panel.surface_id = 0
		return false
	}
	wayland.message_begin(&m, s.input_panel_id, wayland.ZWP_INPUT_PANEL_V1_REQUEST_GET_INPUT_PANEL_SURFACE)
	wayland.put_new_id(&m, panel_id)
	wayland.put_object(&m, surface_id)
	if err := wayland.send(&s.conn, &m); err != nil {
		fmt.eprintfln("kwin: get_input_panel_surface failed: %v", err)
		send_empty_request(s, s.panel.surface_id, WL_SURFACE_REQUEST_DESTROY, "panel wl_surface.destroy")
		s.panel.surface_id = 0
		return false
	}
	s.panel.panel_surface_id = panel_id

	send_empty_request(
		s,
		panel_id,
		wayland.ZWP_INPUT_PANEL_SURFACE_V1_REQUEST_SET_OVERLAY_PANEL,
		"set_overlay_panel",
	)
	return true
}

@(private, require_results)
panel_ensure_text :: proc(p: ^Panel) -> bool {
	if p.text_loaded {
		return true
	}
	if p.text_failed {
		return false
	}
	if err := text.load(&p.text, context.allocator); err != nil {
		p.text_failed = true
		fmt.eprintfln("kwin: text engine load failed (%v); candidate panel disabled", err)
		return false
	}
	if err := text.set_pixel_size(&p.text, PANEL_FONT_PX); err != nil {
		fmt.eprintfln("kwin: text set_pixel_size(%d) failed: %v", PANEL_FONT_PX, err)
	}
	p.text_loaded = true
	return true
}

@(private)
panel_draw :: proc(
	p: ^Panel,
	pixels: []u32,
	w, h: i32,
	items: []Panel_Item,
	words: []string,
	label_bufs: [][1]byte,
	label_ws: []int,
	ascent, line_h: i32,
) {
	bg := canvas.rgba(30, 30, 38, 240)
	border := canvas.rgba(72, 76, 92, 255)
	sel_bg := canvas.rgba(56, 114, 210, 255)
	fg_normal := canvas.rgba(235, 238, 245, 255)
	fg_selected := canvas.rgba(255, 255, 255, 255)
	fg_label := canvas.rgba(165, 174, 192, 255)

	c := canvas.canvas_make(pixels, w, h, w)
	canvas.clear(&c, canvas.rgba(0, 0, 0, 0))
	bounds := canvas.Rect{0, 0, w, h}
	canvas.fill_rounded_rect(&c, bounds, PANEL_CORNER_RADIUS, bg)
	canvas.stroke_rounded_rect(&c, bounds, PANEL_CORNER_RADIUS, 1, border)

	for item, i in items {
		if item.selected {
			sel_rect := canvas.Rect{i32(item.x), i32(item.y), i32(item.w), i32(item.h)}
			canvas.fill_rounded_rect(&c, sel_rect, PANEL_ITEM_RADIUS, sel_bg)
		}
		baseline := i32(item.y + (item.h - int(line_h)) / 2) + ascent
		tx := i32(item.x + PANEL_PAD)
		label_str := string(label_bufs[i][:])
		label_color := fg_selected if item.selected else fg_label
		word_color := fg_selected if item.selected else fg_normal
		_, _ = text.draw(&p.text, &c, tx, baseline, label_str, label_color, i32(label_ws[i] + 4))
		wx := tx + i32(label_ws[i] + PANEL_LABEL_GAP)
		max_word_w := max(i32(item.x + item.w - PANEL_PAD) - wx, i32(0))
		word := words[i]
		if len(word) > search.MAX_WORD_BYTES {
			word = word[:search.MAX_WORD_BYTES]
		}
		_, _ = text.draw(&p.text, &c, wx, baseline, word, word_color, max_word_w)
	}
}

@(private, require_results)
panel_commit_buffer :: proc(s: ^State, buf_id: u32, w, h: i32) -> bool {
	m: wayland.Message
	wayland.message_begin(&m, s.panel.surface_id, WL_SURFACE_REQUEST_ATTACH)
	wayland.put_object(&m, buf_id)
	wayland.put_int(&m, 0)
	wayland.put_int(&m, 0)
	if err := wayland.send(&s.conn, &m); err != nil {
		fmt.eprintfln("kwin: panel wl_surface.attach failed: %v", err)
		return false
	}

	wayland.message_begin(&m, s.panel.surface_id, WL_SURFACE_REQUEST_DAMAGE)
	wayland.put_int(&m, 0)
	wayland.put_int(&m, 0)
	wayland.put_int(&m, w)
	wayland.put_int(&m, h)
	if err := wayland.send(&s.conn, &m); err != nil {
		fmt.eprintfln("kwin: panel wl_surface.damage failed: %v", err)
		return false
	}

	send_empty_request(s, s.panel.surface_id, WL_SURFACE_REQUEST_COMMIT, "panel wl_surface.commit")
	return true
}
