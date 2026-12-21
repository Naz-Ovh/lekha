package main

import "core:slice"
import "core:unicode/utf8"

@(private)
Trie_Build_Child :: struct {
	rune: rune,
	node: int,
}

@(private)
Trie_Build_Node :: struct {
	rune:     rune,
	terminal: bool,
	children: [dynamic]Trie_Build_Child,
}

@(private)
trie_child_less :: proc(a, b: Trie_Build_Child) -> bool {
	return a.rune < b.rune
}

@(private)
trie_put_u16 :: proc(b: []byte, off: int, v: u16) {
	b[off] = byte(v)
	b[off + 1] = byte(v >> 8)
}

@(private)
trie_put_u32 :: proc(b: []byte, off: int, v: u32) {
	b[off] = byte(v)
	b[off + 1] = byte(v >> 8)
	b[off + 2] = byte(v >> 16)
	b[off + 3] = byte(v >> 24)
}

// Builds a breadth-first rune trie from words; duplicates are fine, empty words are skipped.
trie_build :: proc(words: []string, allocator := context.allocator) -> (out: []byte, ok: bool) {
	nodes := make([dynamic]Trie_Build_Node, allocator)
	defer {
		for &n in nodes {
			delete(n.children)
		}
		delete(nodes)
	}
	append(&nodes, Trie_Build_Node{rune = 0})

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
				append(&nodes, Trie_Build_Node{rune = r})
				append(&nodes[cur].children, Trie_Build_Child{rune = r, node = child})
			}
			cur = child
		}
		nodes[cur].terminal = true
	}

	for i in 0 ..< len(nodes) {
		slice.sort_by(nodes[i].children[:], trie_child_less)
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
	trie_put_u32(out, 0, u32(total_nodes))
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
		trie_put_u32(out, off, u32(nodes[old].rune))
		trie_put_u32(out, off + 4, first_child)
		trie_put_u16(out, off + 8, u16(cc))
		trie_put_u16(out, off + 10, flags)
	}
	return out, true
}
