package dict

import "core:strings"
import "core:unicode/utf8"

Trie :: struct {
	raw:        string,
	node_count: int,
}

Node :: distinct u32
ROOT :: Node(0)

@(private)
trie_node_size :: 12

@(private)
trie_view :: proc(data: []byte) -> string {
	if len(data) == 0 {
		return ""
	}
	return strings.string_from_ptr((^byte)(raw_data(data)), len(data))
}

@(private)
trie_get_u16 :: proc(s: string, off: int) -> u16 {
	return u16(s[off]) | (u16(s[off + 1]) << 8)
}

@(private)
trie_get_u32 :: proc(s: string, off: int) -> u32 {
	return u32(s[off]) |
		(u32(s[off + 1]) << 8) |
		(u32(s[off + 2]) << 16) |
		(u32(s[off + 3]) << 24)
}

// Opens and validates a trie section without allocating.
trie_open :: proc(data: []byte) -> (t: Trie, err: Error) {
	total := u64(len(data))
	if total < 4 {
		return t, .Truncated
	}
	raw := trie_view(data)
	count_u := trie_get_u32(raw, 0)
	table_end := u64(4) + u64(count_u) * u64(trie_node_size)
	if table_end > total {
		return t, .Truncated
	}
	if table_end != total {
		return t, .Bad_Section
	}
	if count_u == 0 {
		return t, .Bad_Section
	}
	if trie_get_u32(raw, 4) != 0 {
		return t, .Bad_Section
	}
	count := int(count_u)
	for i in 0 ..< count {
		off := 4 + i * trie_node_size
		first := trie_get_u32(raw, off + 4)
		cc := trie_get_u16(raw, off + 8)
		if u64(first) + u64(cc) > u64(count_u) {
			return t, .Bad_Section
		}
		prev_rune: u32
		for k in 0 ..< int(cc) {
			coff := 4 + (int(first) + k) * trie_node_size
			r := trie_get_u32(raw, coff)
			if k > 0 && r <= prev_rune {
				return t, .Bad_Order
			}
			prev_rune = r
		}
	}
	t = Trie{raw = raw, node_count = count}
	return t, .None
}

// Binary-searches the children of node n for rune r.
trie_step :: proc(t: Trie, n: Node, r: rune) -> (child: Node, ok: bool) {
	idx := int(u32(n))
	if idx < 0 || idx >= t.node_count {
		return ROOT, false
	}
	off := 4 + idx * trie_node_size
	first := int(trie_get_u32(t.raw, off + 4))
	cc := int(trie_get_u16(t.raw, off + 8))
	lo := 0
	hi := cc
	for lo < hi {
		mid := lo + (hi - lo) / 2
		coff := 4 + (first + mid) * trie_node_size
		nr := rune(trie_get_u32(t.raw, coff))
		if nr == r {
			return Node(u32(first + mid)), true
		}
		if nr < r {
			lo = mid + 1
		} else {
			hi = mid
		}
	}
	return ROOT, false
}

// Steps through every rune of s; ok is false at the first missing child.
trie_walk :: proc(t: Trie, n: Node, s: string) -> (end: Node, ok: bool) {
	cur := n
	rest := s
	for len(rest) > 0 {
		r, size := utf8.decode_rune_in_string(rest)
		next, found := trie_step(t, cur, r)
		if !found {
			return cur, false
		}
		cur = next
		rest = rest[size:]
	}
	return cur, true
}

// Reports whether a word ends at node n.
trie_is_word :: proc(t: Trie, n: Node) -> bool {
	idx := int(u32(n))
	if idx < 0 || idx >= t.node_count {
		return false
	}
	off := 4 + idx * trie_node_size
	return (trie_get_u16(t.raw, off + 10) & 1) != 0
}

// Reports whether node n has at least one child in the trie.
trie_has_children :: proc(t: Trie, n: Node) -> bool {
	idx := int(u32(n))
	if idx < 0 || idx >= t.node_count {
		return false
	}
	off := 4 + idx * trie_node_size
	return trie_get_u16(t.raw, off + 8) > 0
}

// Returns the number of nodes including the root.
trie_node_count :: proc(t: Trie) -> int {
	return t.node_count
}
