module a11y

// AT-SPI2 introspection XML exposed at /org/a11y/atspi/accessible/witty/terminal.
pub const atspi_introspection_xml = '<node>
  <interface name="org.a11y.atspi.Accessible">
    <property name="Name" type="s" access="read"/>
    <property name="Description" type="s" access="read"/>
    <property name="Locale" type="s" access="read"/>
    <method name="GetRole"><arg direction="out" type="u"/></method>
    <method name="GetRoleName"><arg direction="out" type="s"/></method>
    <method name="GetLocalizedRoleName"><arg direction="out" type="s"/></method>
    <method name="GetInterfaces"><arg direction="out" type="as"/></method>
    <method name="GetAttributes"><arg direction="out" type="a{ss}"/></method>
  </interface>
  <interface name="org.a11y.atspi.Text">
    <property name="CharacterCount" type="i" access="read"/>
    <property name="CaretOffset" type="i" access="read"/>
    <method name="GetText">
      <arg direction="in" type="i" name="startOffset"/>
      <arg direction="in" type="i" name="endOffset"/>
      <arg direction="out" type="s"/>
    </method>
    <method name="GetTextAtOffset">
      <arg direction="in" type="i" name="offset"/>
      <arg direction="in" type="u" name="granularity"/>
      <arg direction="out" type="s"/>
      <arg direction="out" type="i"/>
      <arg direction="out" type="i"/>
    </method>
    <method name="GetCharacterAtOffset">
      <arg direction="in" type="i" name="offset"/>
      <arg direction="out" type="i"/>
    </method>
    <method name="GetNSelections"><arg direction="out" type="i"/></method>
    <method name="GetSelection">
      <arg direction="in" type="i" name="selectionNum"/>
      <arg direction="out" type="i"/>
      <arg direction="out" type="i"/>
    </method>
  </interface>
  <interface name="org.a11y.atspi.Component">
    <method name="GetLayer"><arg direction="out" type="u"/></method>
    <method name="GrabFocus"><arg direction="out" type="b"/></method>
  </interface>
</node>'

pub const atspi_interfaces = [
	'org.a11y.atspi.Accessible',
	'org.a11y.atspi.Text',
	'org.a11y.atspi.Component',
]

// AtspiTextGranularity matches org.a11y.atspi.TextGranularity values.
pub enum AtspiTextGranularity as u32 {
	char_     = 0
	word      = 1
	sentence  = 2
	line      = 3
	paragraph = 4
}

pub struct AtspiTextSlice {
pub:
	text  string
	start int
	end   int
}

pub fn atspi_get_text(snap &TextSnapshot, start int, end int) string {
	eff_end := if end < 0 { snap.char_count } else { end }
	return snap.substring_char(start, eff_end)
}

pub fn atspi_get_char_at_offset(snap &TextSnapshot, offset int) int {
	if offset < 0 || offset >= snap.char_count {
		return 0
	}
	sub := snap.substring_char(offset, offset + 1)
	rs := sub.runes()
	return if rs.len > 0 { int(rs[0]) } else { 0 }
}

pub fn atspi_get_text_at_offset(snap &TextSnapshot, offset int, granularity AtspiTextGranularity) AtspiTextSlice {
	if snap.char_count == 0 {
		return AtspiTextSlice{}
	}
	clamped := clamp_int(offset, 0, snap.char_count)
	match granularity {
		.char_ {
			if clamped >= snap.char_count {
				return AtspiTextSlice{
					start: snap.char_count
					end:   snap.char_count
				}
			}
			return AtspiTextSlice{
				text:  snap.substring_char(clamped, clamped + 1)
				start: clamped
				end:   clamped + 1
			}
		}
		.line, .paragraph, .sentence {
			line := snap.line_at_char(clamped)
			bounds := snap.line_bounds_char(line)
			return AtspiTextSlice{
				text:  snap.substring_char(bounds.start, bounds.end)
				start: bounds.start
				end:   bounds.end
			}
		}
		.word {
			rs := snap.text.runes()
			mut start := if clamped >= rs.len { rs.len - 1 } else { clamped }
			mut end := start
			for start > 0 && !is_word_boundary(rs[start - 1]) {
				start--
			}
			for end < rs.len && !is_word_boundary(rs[end]) {
				end++
			}
			return AtspiTextSlice{
				text:  if end > start { rs[start..end].string() } else { '' }
				start: start
				end:   end
			}
		}
	}
}

fn is_word_boundary(r rune) bool {
	return r in [` `, `\t`, `\n`, `\r`, `/`, `:`, `;`, `,`, `.`, `(`, `)`, `[`, `]`, `{`, `}`]
}
