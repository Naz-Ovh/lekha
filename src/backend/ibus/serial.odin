#+build linux

// IBus serializable value encoders over onaz:platform/linux/dbus.
package ibus

import "onaz:platform/linux/dbus"

TEXT_SIG :: "(sa{sv}sv)"
ATTRLIST_SIG :: "(sa{sv}av)"
TABLE_SIG :: "(sa{sv}uubbiavav)"

@(private)
label_strings := [10]string{"0", "1", "2", "3", "4", "5", "6", "7", "8", "9"}

// put_text appends the variant-wrapped IBusText with an empty IBusAttrList.
put_text :: proc(w: ^dbus.Writer, text: string) {
	put_text_variant(w, text)
}

// put_lookup_table appends the variant-wrapped IBusLookupTable with "0".."9" labels.
put_lookup_table :: proc(w: ^dbus.Writer, cands: []string, cursor: int, page_size: int, vertical: bool) {
	dbus.w_variant(w, TABLE_SIG)
	dbus.w_align(w, 8)
	dbus.w_string(w, "IBusLookupTable")
	put_empty_attachments(w)
	dbus.w_u32(w, u32(max(page_size, 0)))
	dbus.w_u32(w, u32(max(cursor, 0)))
	dbus.w_bool(w, true)
	dbus.w_bool(w, true)
	dbus.w_i32(w, 1 if vertical else 0)
	put_text_array(w, cands)
	put_label_array(w, min(len(cands), len(label_strings)))
}

@(private)
put_text_variant :: proc(w: ^dbus.Writer, text: string) {
	dbus.w_variant(w, TEXT_SIG)
	dbus.w_align(w, 8)
	dbus.w_string(w, "IBusText")
	put_empty_attachments(w)
	dbus.w_string(w, text)
	dbus.w_variant(w, ATTRLIST_SIG)
	dbus.w_align(w, 8)
	dbus.w_string(w, "IBusAttrList")
	put_empty_attachments(w)
	len_pos, start := dbus.w_array_begin(w, 1)
	dbus.w_array_end(w, len_pos, start)
}

@(private)
put_empty_attachments :: proc(w: ^dbus.Writer) {
	len_pos, start := dbus.w_array_begin(w, 8)
	dbus.w_array_end(w, len_pos, start)
}

@(private)
put_text_array :: proc(w: ^dbus.Writer, texts: []string) {
	len_pos, start := dbus.w_array_begin(w, 1)
	for text in texts {
		put_text_variant(w, text)
	}
	dbus.w_array_end(w, len_pos, start)
}

@(private)
put_label_array :: proc(w: ^dbus.Writer, count: int) {
	len_pos, start := dbus.w_array_begin(w, 1)
	for i in 0 ..< count {
		put_text_variant(w, label_strings[i])
	}
	dbus.w_array_end(w, len_pos, start)
}
