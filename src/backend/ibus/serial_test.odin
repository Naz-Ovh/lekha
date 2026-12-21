#+build linux

package ibus

import "core:testing"
import "onaz:platform/linux/dbus"

@(private)
expect_text_variant :: proc(t: ^testing.T, v: dbus.Value, want_text: string) {
	vv, is_variant := v.(dbus.Variant_Value)
	if !testing.expect(t, is_variant, "value is a variant") {
		return
	}
	testing.expect_value(t, vv.sig, TEXT_SIG)
	if !testing.expect(t, vv.val != nil, "variant holds a value") {
		return
	}
	st, is_struct := vv.val^.(dbus.Struct_Value)
	if !testing.expect(t, is_struct, "IBusText is a struct") {
		return
	}
	if !testing.expect_value(t, len(st.fields), 4) {
		return
	}
	type_name, type_ok := st.fields[0].(string)
	testing.expect(t, type_ok)
	testing.expect_value(t, type_name, "IBusText")
	attachments, att_ok := st.fields[1].([]dbus.Dict_Entry)
	testing.expect(t, att_ok)
	testing.expect_value(t, len(attachments), 0)
	text, text_ok := st.fields[2].(string)
	testing.expect(t, text_ok)
	testing.expect_value(t, text, want_text)
	attrs, attrs_ok := st.fields[3].(dbus.Variant_Value)
	if !testing.expect(t, attrs_ok, "attrs is a variant") {
		return
	}
	testing.expect_value(t, attrs.sig, ATTRLIST_SIG)
	if !testing.expect(t, attrs.val != nil, "attr list has a value") {
		return
	}
	al, al_ok := attrs.val^.(dbus.Struct_Value)
	if !testing.expect(t, al_ok, "IBusAttrList is a struct") {
		return
	}
	if !testing.expect_value(t, len(al.fields), 3) {
		return
	}
	al_name, al_name_ok := al.fields[0].(string)
	testing.expect(t, al_name_ok)
	testing.expect_value(t, al_name, "IBusAttrList")
	al_att, al_att_ok := al.fields[1].([]dbus.Dict_Entry)
	testing.expect(t, al_att_ok)
	testing.expect_value(t, len(al_att), 0)
	al_attrs, al_attrs_ok := al.fields[2].([]dbus.Value)
	testing.expect(t, al_attrs_ok)
	testing.expect_value(t, len(al_attrs), 0)
}

@(test)
test_put_text :: proc(t: ^testing.T) {
	w := dbus.writer_make(context.allocator)
	defer delete(w.buf)
	put_text(&w, "লেখা")
	r := dbus.reader_make(dbus.writer_bytes(&w))
	v, ok := dbus.read_value(&r, "v", context.allocator)
	defer dbus.value_free(v, context.allocator)
	if !testing.expect(t, ok, "decode IBusText variant") {
		return
	}
	testing.expect(t, r.ok, "reader still valid")
	expect_text_variant(t, v, "লেখা")
}

@(test)
test_put_lookup_table :: proc(t: ^testing.T) {
	w := dbus.writer_make(context.allocator)
	defer delete(w.buf)
	cands := []string{"লেখা", "লেখক", "লেখো"}
	put_lookup_table(&w, cands, 1, 9, true)
	r := dbus.reader_make(dbus.writer_bytes(&w))
	v, ok := dbus.read_value(&r, "v", context.allocator)
	defer dbus.value_free(v, context.allocator)
	if !testing.expect(t, ok, "decode IBusLookupTable variant") {
		return
	}
	testing.expect(t, r.ok, "reader still valid")
	vv, is_variant := v.(dbus.Variant_Value)
	if !testing.expect(t, is_variant) {
		return
	}
	testing.expect_value(t, vv.sig, TABLE_SIG)
	if !testing.expect(t, vv.val != nil) {
		return
	}
	st, is_struct := vv.val^.(dbus.Struct_Value)
	if !testing.expect(t, is_struct) {
		return
	}
	if !testing.expect_value(t, len(st.fields), 9) {
		return
	}
	type_name, type_ok := st.fields[0].(string)
	testing.expect(t, type_ok)
	testing.expect_value(t, type_name, "IBusLookupTable")
	attachments, att_ok := st.fields[1].([]dbus.Dict_Entry)
	testing.expect(t, att_ok)
	testing.expect_value(t, len(attachments), 0)
	page_size, ps_ok := st.fields[2].(u32)
	testing.expect(t, ps_ok)
	testing.expect_value(t, page_size, u32(9))
	cursor, cur_ok := st.fields[3].(u32)
	testing.expect(t, cur_ok)
	testing.expect_value(t, cursor, u32(1))
	visible, vis_ok := st.fields[4].(bool)
	testing.expect(t, vis_ok)
	testing.expect(t, visible)
	round, round_ok := st.fields[5].(bool)
	testing.expect(t, round_ok)
	testing.expect(t, round)
	orientation, ori_ok := st.fields[6].(i32)
	testing.expect(t, ori_ok)
	testing.expect_value(t, orientation, i32(1))
	decoded_cands, cands_ok := st.fields[7].([]dbus.Value)
	if !testing.expect(t, cands_ok) {
		return
	}
	if testing.expect_value(t, len(decoded_cands), len(cands)) {
		for i in 0 ..< len(cands) {
			expect_text_variant(t, decoded_cands[i], cands[i])
		}
	}
	decoded_labels, labels_ok := st.fields[8].([]dbus.Value)
	if !testing.expect(t, labels_ok) {
		return
	}
	if testing.expect_value(t, len(decoded_labels), len(cands)) {
		for i in 0 ..< len(cands) {
			expect_text_variant(t, decoded_labels[i], label_strings[i])
		}
	}
}

@(test)
test_put_lookup_table_horizontal_empty :: proc(t: ^testing.T) {
	w := dbus.writer_make(context.allocator)
	defer delete(w.buf)
	put_lookup_table(&w, nil, 0, 5, false)
	r := dbus.reader_make(dbus.writer_bytes(&w))
	v, ok := dbus.read_value(&r, "v", context.allocator)
	defer dbus.value_free(v, context.allocator)
	if !testing.expect(t, ok, "decode empty IBusLookupTable") {
		return
	}
	testing.expect(t, r.ok, "reader still valid")
	vv, is_variant := v.(dbus.Variant_Value)
	if !testing.expect(t, is_variant) {
		return
	}
	if !testing.expect(t, vv.sig == TABLE_SIG && vv.val != nil) {
		return
	}
	st, is_struct := vv.val^.(dbus.Struct_Value)
	if !testing.expect(t, is_struct && len(st.fields) == 9) {
		return
	}
	page_size, ps_ok := st.fields[2].(u32)
	testing.expect(t, ps_ok)
	testing.expect_value(t, page_size, u32(5))
	orientation, ori_ok := st.fields[6].(i32)
	testing.expect(t, ori_ok)
	testing.expect_value(t, orientation, i32(0))
	decoded_cands, cands_ok := st.fields[7].([]dbus.Value)
	testing.expect(t, cands_ok)
	testing.expect_value(t, len(decoded_cands), 0)
	decoded_labels, labels_ok := st.fields[8].([]dbus.Value)
	testing.expect(t, labels_ok)
	testing.expect_value(t, len(decoded_labels), 0)
}
