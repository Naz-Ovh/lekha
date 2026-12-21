package dict

Section_Kind :: enum u32 {
	Words           = 1,
	Patterns        = 2,
	Common_Suffixes = 3,
	Suffix          = 4,
	Autocorrect     = 5,
	Probhat         = 6,
}

Blob :: struct {
	words:           Trie,
	patterns:        Str_Map,
	common_suffixes: Str_Map,
	suffix:          Str_Map,
	autocorrect:     Str_Map,
	probhat:         Str_Map,
}

@(private)
BLOB_MAGIC :: "LEKHADB1"
@(private)
BLOB_VERSION :: u32(1)
@(private)
BLOB_HEADER_SIZE :: 16
@(private)
BLOB_SECTION_SIZE :: 12
@(private)
SECTION_KIND_COUNT :: 6

@(private)
blob_get_u32 :: proc(data: []byte, off: int) -> u32 {
	return u32(data[off]) |
		(u32(data[off + 1]) << 8) |
		(u32(data[off + 2]) << 16) |
		(u32(data[off + 3]) << 24)
}

// Opens and validates the blob container and all six sections without allocating.
@(require_results)
blob_open :: proc(data: []byte) -> (b: Blob, err: Error) {
	total := u64(len(data))
	if total < 8 {
		return b, .Truncated
	}
	magic := BLOB_MAGIC
	for i in 0 ..< 8 {
		if data[i] != magic[i] {
			return b, .Bad_Magic
		}
	}
	if total < 12 {
		return b, .Truncated
	}
	if blob_get_u32(data, 8) != BLOB_VERSION {
		return b, .Bad_Version
	}
	if total < BLOB_HEADER_SIZE {
		return b, .Truncated
	}
	count := blob_get_u32(data, 12)
	table_end := u64(BLOB_HEADER_SIZE) + u64(count) * u64(BLOB_SECTION_SIZE)
	if table_end > total {
		return b, .Truncated
	}

	seen: [SECTION_KIND_COUNT]bool
	section_data: [SECTION_KIND_COUNT][]byte
	for i in 0 ..< int(count) {
		off := BLOB_HEADER_SIZE + i * BLOB_SECTION_SIZE
		kind := blob_get_u32(data, off)
		if kind < 1 || kind > SECTION_KIND_COUNT {
			return b, .Bad_Section
		}
		ki := int(kind - 1)
		if seen[ki] {
			return b, .Bad_Section
		}
		seen[ki] = true
		so := u64(blob_get_u32(data, off + 4))
		sl := u64(blob_get_u32(data, off + 8))
		if so < table_end || so > total || sl > total - so {
			return b, .Bad_Section
		}
		section_data[ki] = data[int(so):int(so + sl)]
	}
	for i in 0 ..< SECTION_KIND_COUNT {
		if !seen[i] {
			return b, .Bad_Section
		}
	}

	words, words_err := trie_open(section_data[int(Section_Kind.Words) - 1])
	if words_err != .None {
		return b, words_err
	}
	patterns, patterns_err := str_map_open(section_data[int(Section_Kind.Patterns) - 1])
	if patterns_err != .None {
		return b, patterns_err
	}
	common, common_err := str_map_open(section_data[int(Section_Kind.Common_Suffixes) - 1])
	if common_err != .None {
		return b, common_err
	}
	suffix, suffix_err := str_map_open(section_data[int(Section_Kind.Suffix) - 1])
	if suffix_err != .None {
		return b, suffix_err
	}
	autocorrect, autocorrect_err := str_map_open(section_data[int(Section_Kind.Autocorrect) - 1])
	if autocorrect_err != .None {
		return b, autocorrect_err
	}
	probhat, probhat_err := str_map_open(section_data[int(Section_Kind.Probhat) - 1])
	if probhat_err != .None {
		return b, probhat_err
	}

	b = Blob{
		words           = words,
		patterns        = patterns,
		common_suffixes = common,
		suffix          = suffix,
		autocorrect     = autocorrect,
		probhat         = probhat,
	}
	return b, .None
}
