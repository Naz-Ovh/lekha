package config

import toml "onaz:encoding/toml"

// Candidate list orientation.
Orientation :: enum u8 {
	Horizontal,
	Vertical,
}

// Validated Lekha settings.
Config :: struct {
	avro:           bool,
	probhat:        bool,
	orientation:    Orientation,
	max_candidates: int,
	show_english:   bool,
	autocorrect:    bool,
	remember_picks: bool,
}

// Default settings, also used when config.toml is missing.
DEFAULT :: Config{
	avro           = true,
	probhat        = false,
	orientation    = .Horizontal,
	max_candidates = 10,
	show_english   = true,
	autocorrect    = true,
	remember_picks = true,
}

// One validation problem: key is static or a slice of the input, reason is static.
Warning :: struct {
	key:    string,
	reason: string,
}

// Parse output: validated config plus up to 16 warnings.
Parse_Result :: struct {
	config:        Config,
	warnings:      [16]Warning,
	warning_count: int,
}

@(private)
add_warning :: proc(res: ^Parse_Result, key, reason: string) {
	if res.warning_count < len(res.warnings) {
		res.warnings[res.warning_count] = Warning{key = key, reason = reason}
		res.warning_count += 1
	}
}

@(private)
parse_bool :: proc(node: ^toml.Node, dst: ^bool, key: string, res: ^Parse_Result) {
	if node == nil {
		return
	}
	value, ok := toml.as_bool(node)
	if !ok {
		add_warning(res, key, "expected bool")
		return
	}
	dst^ = value
}

@(private)
parse_layouts :: proc(node: ^toml.Node, res: ^Parse_Result) {
	if node == nil || node.kind != .Table {
		add_warning(res, "layouts", "expected table")
		return
	}
	for i in 0 ..< toml.table_len(node) {
		key, val, ok := toml.table_at(node, i)
		if !ok {
			break
		}
		switch key {
		case "avro":
			parse_bool(val, &res.config.avro, "layouts.avro", res)
		case "probhat":
			parse_bool(val, &res.config.probhat, "layouts.probhat", res)
		case:
			add_warning(res, key, "unknown key")
		}
	}
}

@(private)
parse_candidates :: proc(node: ^toml.Node, res: ^Parse_Result) {
	if node == nil || node.kind != .Table {
		add_warning(res, "candidates", "expected table")
		return
	}
	for i in 0 ..< toml.table_len(node) {
		key, val, ok := toml.table_at(node, i)
		if !ok {
			break
		}
		switch key {
		case "orientation":
			value, is_str := toml.as_string(val)
			if !is_str {
				add_warning(res, "candidates.orientation", "expected string")
				continue
			}
			switch value {
			case "horizontal":
				res.config.orientation = .Horizontal
			case "vertical":
				res.config.orientation = .Vertical
			case:
				add_warning(res, "candidates.orientation", "unknown orientation")
			}
		case "max_candidates":
			value, is_int := toml.as_int(val)
			if !is_int {
				add_warning(res, "candidates.max_candidates", "expected integer")
				continue
			}
			if value < 1 || value > 10 {
				add_warning(res, "candidates.max_candidates", "out of range 1..10")
				continue
			}
			res.config.max_candidates = int(value)
		case "show_english":
			parse_bool(val, &res.config.show_english, "candidates.show_english", res)
		case "autocorrect":
			parse_bool(val, &res.config.autocorrect, "candidates.autocorrect", res)
		case "remember_picks":
			parse_bool(val, &res.config.remember_picks, "candidates.remember_picks", res)
		case:
			add_warning(res, key, "unknown key")
		}
	}
}

// Parse config.toml text into a Config; never fails, bad values become warnings.
@(require_results)
config_parse :: proc(text: string, allocator := context.allocator) -> Parse_Result {
	res := Parse_Result{config = DEFAULT}

	doc, status := toml.parse(text, allocator = allocator)
	defer toml.document_destroy(&doc)
	if status != .Ok {
		res.config = DEFAULT
		add_warning(&res, "", "invalid TOML")
		return res
	}
	root := toml.document_root(&doc)
	if root == nil {
		res.config = DEFAULT
		add_warning(&res, "", "invalid TOML")
		return res
	}

	for i in 0 ..< toml.table_len(root) {
		key, val, ok := toml.table_at(root, i)
		if !ok {
			break
		}
		switch key {
		case "layouts":
			parse_layouts(val, &res)
		case "candidates":
			parse_candidates(val, &res)
		case:
			add_warning(&res, key, "unknown key")
		}
	}
	return res
}
