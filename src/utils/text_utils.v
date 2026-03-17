module utils

pub fn pascal_case_to_snake_case(s string) string {
	mut res := ''
	for index, c in s {
		if c.ascii_str().is_upper() || c.is_digit() {
			if index > 0 {
				res += '_'
			}
			res += c.ascii_str().to_lower()
		} else {
			res += c.ascii_str()
		}
	}
	return res
}

pub fn snake_case_to_camel_case(s string) string {
	mut res := ''
	mut upper := false
	for c in s {
		if c == `_` {
			upper = true
		} else {
			if upper {
				res += c.ascii_str().to_upper()
				upper = false
			} else {
				res += c.ascii_str()
			}
		}
	}
	return res
}

// compute_offset returns a byte offset from the given LSP position.
// The column is expressed in UTF-16 code units, as required by the LSP
// specification. Multi-byte UTF-8 characters and characters outside the
// Basic Multilingual Plane (which occupy two UTF-16 code units) are
// handled correctly.
pub fn compute_offset(src string, line int, col int) int {
	mut offset := 0
	mut src_line := 0
	mut src_col_utf16 := 0 // UTF-16 code-unit count within the current line
	src_len := src.len
	for i := 0; i < src_len; i++ {
		byt := src[i]
		is_lf := byt == `\n`
		is_crlf := i + 1 < src_len && byt == `\r` && src[i + 1] == `\n`
		is_eol := is_lf || is_crlf
		if src_line == line && src_col_utf16 == col {
			return offset
		}
		if is_eol {
			if src_line == line && col > src_col_utf16 {
				return -1
			}
			src_line++
			src_col_utf16 = 0
			if is_crlf {
				offset += 2
				i++
			} else {
				offset++
			}
			continue
		}
		// Determine the byte width of this UTF-8 code point and how many
		// UTF-16 code units it occupies.
		utf8_width := utf8_char_byte_width(byt)
		code_point := utf8_decode_char(src, i, utf8_width)
		// Code points >= U+10000 require a surrogate pair in UTF-16 (2 units).
		utf16_width := if code_point >= u32(0x10000) { 2 } else { 1 }
		src_col_utf16 += utf16_width
		offset += utf8_width
		i += utf8_width - 1 // the for-loop will add 1 more
	}
	return offset
}

// utf8_char_byte_width returns the byte width of a UTF-8 code point given its
// leading byte.
fn utf8_char_byte_width(lead u8) int {
	if lead & 0x80 == 0 {
		return 1
	} else if lead & 0xE0 == 0xC0 {
		return 2
	} else if lead & 0xF0 == 0xE0 {
		return 3
	} else if lead & 0xF8 == 0xF0 {
		return 4
	}
	return 1 // invalid byte, treat as single
}

// utf8_decode_char decodes one UTF-8 code point from src starting at byte
// index i with a known byte width w. Returns the code point as u32 to avoid
// signed-shift warnings.
fn utf8_decode_char(src string, i int, w int) u32 {
	src_len := src.len
	if i >= src_len {
		return 0
	}
	b0 := u32(src[i])
	if w == 1 {
		return b0
	}
	if w == 2 && i + 1 < src_len {
		return ((b0 & 0x1F) << 6) | (u32(src[i + 1]) & 0x3F)
	}
	if w == 3 && i + 2 < src_len {
		return ((b0 & 0x0F) << 12) | ((u32(src[i + 1]) & 0x3F) << 6) | (u32(src[i + 2]) & 0x3F)
	}
	if w == 4 && i + 3 < src_len {
		return ((b0 & 0x07) << 18) | ((u32(src[i + 1]) & 0x3F) << 12) | ((u32(src[i + 2]) & 0x3F) << 6) | (u32(src[i + 3]) & 0x3F)
	}
	return b0
}

// utf8_byte_col_to_utf16_col converts a byte-based column (as returned by
// tree-sitter) to a UTF-16 code unit count, given the text of the line.
// Use this when building LSP Range positions from tree-sitter node points.
pub fn utf8_byte_col_to_utf16_col(line_text string, byte_col int) int {
	mut utf16_col := 0
	mut byte_pos := 0
	line_len := line_text.len
	for byte_pos < byte_col && byte_pos < line_len {
		w := utf8_char_byte_width(line_text[byte_pos])
		cp := utf8_decode_char(line_text, byte_pos, w)
		utf16_col += if cp >= u32(0x10000) { 2 } else { 1 }
		byte_pos += w
	}
	return utf16_col
}
