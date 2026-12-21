package dict

import "core:slice"
import "core:testing"
import "core:unicode/utf8"

@(private)
Test_Trie_Child :: struct {
	rune: rune,
	node: int,
}

@(private)
Test_Trie_Node :: struct {
	rune:     rune,
	terminal: bool,
	children: [dynamic]Test_Trie_Child,
}

@(private)
test_trie_child_less :: proc(a, b: Test_Trie_Child) -> bool {
	return a.rune < b.rune
}

@(private)
test_trie_put_u16 :: proc(b: []byte, off: int, v: u16) {
	b[off] = byte(v)
	b[off + 1] = byte(v >> 8)
}

@(private)
test_trie_put_u32 :: proc(b: []byte, off: int, v: u32) {
	b[off] = byte(v)
	b[off + 1] = byte(v >> 8)
	b[off + 2] = byte(v >> 16)
	b[off + 3] = byte(v >> 24)
}

@(private)
test_trie_build :: proc(words: []string, allocator := context.allocator) -> (out: []byte, ok: bool) {
	nodes := make([dynamic]Test_Trie_Node, allocator)
	defer {
		for &n in nodes {
			delete(n.children)
		}
		delete(nodes)
	}
	append(&nodes, Test_Trie_Node{rune = 0})

	for word in words {
		if len(word) == 0 {
			continue
		}
		cur := 0
		rest := word
		for len(rest) > 0 {
			r, size := utf8.decode_rune_in_string(rest)
			rest = rest[size:]
			child := -1
			for c in nodes[cur].children {
				if c.rune == r {
					child = c.node
					break
				}
			}
			if child < 0 {
				child = len(nodes)
				append(&nodes, Test_Trie_Node{rune = r})
				append(&nodes[cur].children, Test_Trie_Child{rune = r, node = child})
			}
			cur = child
		}
		nodes[cur].terminal = true
	}

	for i in 0 ..< len(nodes) {
		slice.sort_by(nodes[i].children[:], test_trie_child_less)
		if len(nodes[i].children) > 0xFFFF {
			return nil, false
		}
	}

	total_nodes := len(nodes)
	if u64(total_nodes) > 0xFFFF_FFFF {
		return nil, false
	}
	order := make([]int, total_nodes, allocator)
	defer delete(order, allocator)
	new_index := make([]int, total_nodes, allocator)
	defer delete(new_index, allocator)
	order[0] = 0
	new_index[0] = 0
	head := 0
	count := 1
	for head < count {
		old := order[head]
		for c in nodes[old].children {
			order[count] = c.node
			new_index[c.node] = count
			count += 1
		}
		head += 1
	}
	if count != total_nodes {
		return nil, false
	}

	total := u64(4) + u64(total_nodes) * 12
	out = make([]byte, int(total), allocator)
	test_trie_put_u32(out, 0, u32(total_nodes))
	for ni in 0 ..< total_nodes {
		old := order[ni]
		cc := len(nodes[old].children)
		first_child: u32 = 0
		if cc > 0 {
			first_child = u32(new_index[nodes[old].children[0].node])
		}
		flags: u16 = 0
		if nodes[old].terminal {
			flags = 1
		}
		off := 4 + ni * 12
		test_trie_put_u32(out, off, u32(nodes[old].rune))
		test_trie_put_u32(out, off + 4, first_child)
		test_trie_put_u16(out, off + 8, u16(cc))
		test_trie_put_u16(out, off + 10, flags)
	}
	return out, true
}

@(test)
test_trie_walk_words :: proc(t: ^testing.T) {
	words := []string{"আম", "আমি", "আমার", "নদী"}
	blob, ok := test_trie_build(words)
	defer delete(blob)
	testing.expect(t, ok)
	tr, err := trie_open(blob)
	testing.expect_value(t, err, Error.None)
	testing.expect_value(t, trie_node_count(tr), 9)

	end, walked := trie_walk(tr, ROOT, "আমি")
	testing.expect(t, walked)
	testing.expect(t, trie_is_word(tr, end))

	end, walked = trie_walk(tr, ROOT, "আ")
	testing.expect(t, walked)
	testing.expect(t, !trie_is_word(tr, end))

	end, walked = trie_walk(tr, ROOT, "আমা")
	testing.expect(t, walked)
	testing.expect(t, !trie_is_word(tr, end))

	end, walked = trie_walk(tr, ROOT, "আমার")
	testing.expect(t, walked)
	testing.expect(t, trie_is_word(tr, end))

	end, walked = trie_walk(tr, ROOT, "আম")
	testing.expect(t, walked)
	testing.expect(t, trie_is_word(tr, end))

	_, walked = trie_walk(tr, ROOT, "নদি")
	testing.expect(t, !walked)

	end, walked = trie_walk(tr, ROOT, "নদী")
	testing.expect(t, walked)
	testing.expect(t, trie_is_word(tr, end))
}

@(test)
test_trie_duplicates_and_empty :: proc(t: ^testing.T) {
	words := []string{"", "আম", "আম", ""}
	blob, ok := test_trie_build(words)
	defer delete(blob)
	testing.expect(t, ok)
	tr, err := trie_open(blob)
	testing.expect_value(t, err, Error.None)
	testing.expect_value(t, trie_node_count(tr), 3)
	testing.expect(t, !trie_is_word(tr, ROOT))
	end, walked := trie_walk(tr, ROOT, "আম")
	testing.expect(t, walked)
	testing.expect(t, trie_is_word(tr, end))
}

@(test)
test_trie_truncations :: proc(t: ^testing.T) {
	words := []string{"আম", "আমি", "নদী"}
	blob, ok := test_trie_build(words)
	defer delete(blob)
	testing.expect(t, ok)
	for n in 0 ..< len(blob) {
		_, err := trie_open(blob[:n])
		testing.expect(t, err != .None, "truncation did not fail cleanly")
	}
	_, err := trie_open(blob)
	testing.expect_value(t, err, Error.None)
}

@(test)
test_trie_bad_section :: proc(t: ^testing.T) {
	words := []string{"a", "b"}
	blob, ok := test_trie_build(words)
	defer delete(blob)
	testing.expect(t, ok)

	// root node first_child out of range
	test_trie_put_u32(blob, 8, 0xFFFF)
	_, err := trie_open(blob)
	testing.expect_value(t, err, Error.Bad_Section)

	// swap root children runes so they are no longer ascending
	blob2, ok2 := test_trie_build(words)
	defer delete(blob2)
	testing.expect(t, ok2)
	r1 := blob2[4 + 1 * 12 : 4 + 1 * 12 + 4]
	r2 := blob2[4 + 2 * 12 : 4 + 2 * 12 + 4]
	tmp: [4]u8
	copy(tmp[:], r1)
	copy(r1, r2)
	copy(r2, tmp[:])
	_, err = trie_open(blob2)
	testing.expect_value(t, err, Error.Bad_Order)
}
