module intentions

import lsp
import strings
import core.psi
import lsp.server.tform
import lsp.server.file_diff

// GenerateConstructorIntention generates a `new_<StructName>(field Type, ...) StructName`
// factory function for the struct under the cursor.
//
// V has no language-level constructors, so this pattern is extremely common
// and entirely boilerplate.  Fields that already have a default value in the
// struct definition are omitted from the parameter list (they are set directly).
//
// Trigger: place the cursor on (or inside) a struct name and invoke the
// code-action light-bulb (Alt+Enter / Cmd+. depending on editor).
pub struct GenerateConstructorIntention {
pub:
	id   string = 'velvet.generateConstructor'
	name string = 'Generate constructor'
}

fn (_ &GenerateConstructorIntention) is_available(ctx IntentionContext) bool {
	pos := tform.lsp_position_to_position(ctx.position)
	declaration := find_declaration_at_pos(ctx.containing_file, pos) or { return false }
	if declaration is psi.StructDeclaration {
		// Only offer when a constructor doesn't already exist.
		return !constructor_exists(declaration, ctx.containing_file)
	}
	return false
}

fn (_ &GenerateConstructorIntention) invoke(ctx IntentionContext) ?lsp.WorkspaceEdit {
	pos := tform.lsp_position_to_position(ctx.position)
	declaration := find_declaration_at_pos(ctx.containing_file, pos)?
	if declaration !is psi.StructDeclaration {
		return none
	}
	strukt := declaration as psi.StructDeclaration
	struct_name := strukt.name()
	if struct_name == '' {
		return none
	}

	// Collect fields that require a parameter (no default value, not embedded).
	mut param_fields := []ConstructorField{}
	for field_el in strukt.own_fields() {
		if field_el !is psi.FieldDeclaration {
			continue
		}
		field := field_el as psi.FieldDeclaration
		if field.is_embedded_definition() {
			continue
		}
		field_name := field.name()
		if field_name == '' {
			continue
		}
		// Skip fields that have a default value — they don't need a parameter.
		has_default := if _ := field.default_value() { true } else { false }

		type_text := field_type_text(field)
		param_fields << ConstructorField{
			name:        field_name
			type_text:   type_text
			has_default: has_default
		}
	}

	// Build parameter list: only non-defaulted fields.
	required := param_fields.filter(!it.has_default)

	mut params_sb := strings.new_builder(128)
	for i, f in required {
		if i > 0 { params_sb.write_string(', ') }
		params_sb.write_string('${f.name} ${f.type_text}')
	}
	params_str := params_sb.str()

	// Build the return struct literal.
	mut body_sb := strings.new_builder(256)
	body_sb.write_string('\treturn ${struct_name}{\n')
	for f in required {
		body_sb.write_string('\t\t${f.name}: ${f.name}\n')
	}
	body_sb.write_string('\t}')
	body_str := body_sb.str()

	// Visibility prefix: match the struct's visibility.
	vis := if strukt.is_public() { 'pub ' } else { '' }

	constructor_text := '${vis}fn new_${struct_name_to_snake(struct_name)}(${params_str}) ${struct_name} {\n${body_str}\n}'

	// Insert after the struct's closing brace.
	struct_end_line := strukt.text_range().end_line

	uri := ctx.containing_file.uri()
	mut diff := file_diff.Diff.for_file(uri)
	diff.append_as_next_line(struct_end_line, '\n${constructor_text}')

	return diff.to_workspace_edit()
}

// ---------------------------------------------------------------------------
// Data types
// ---------------------------------------------------------------------------

struct ConstructorField {
	name        string
	type_text   string
	has_default bool
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

// constructor_exists returns true when a function named `new_<struct>` is
// already defined somewhere in the file.
fn constructor_exists(strukt psi.StructDeclaration, file &psi.PsiFile) bool {
	expected := 'new_${struct_name_to_snake(strukt.name())}'
	return source_contains_word(file.text(), expected)
}

// field_type_text returns the source-text spelling of a field's type.
fn field_type_text(field psi.FieldDeclaration) string {
	plain := field.find_child_by_type_or_stub(.plain_type) or { return '' }
	return plain.get_text()
}

// struct_name_to_snake converts PascalCase to snake_case for the constructor
// function name: `MyHttpServer` → `my_http_server`.
fn struct_name_to_snake(name string) string {
	if name == '' { return '' }
	mut sb := strings.new_builder(name.len + 4)
	bytes := name.bytes()
	for i, b in bytes {
		if b >= `A` && b <= `Z` {
			if i > 0 {
				sb.write_u8(`_`)
			}
			sb.write_u8(b + 32) // to lowercase
		} else {
			sb.write_u8(b)
		}
	}
	return sb.str()
}
