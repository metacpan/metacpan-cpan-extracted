/*
	The only code that calls libMultiMarkdown7. See mmd_shim.h for why
	this file must not include perl.h.
*/

#include <stdlib.h>

#include "libMultiMarkdown7.h"
#include "mmd_shim.h"

#define TMX_CONSTANT(name) { #name, (unsigned long) (name) }

const tmx_constant tmx_constants[] = {
	TMX_CONSTANT(FORMAT_HTML),
	TMX_CONSTANT(FORMAT_MMD),

	TMX_CONSTANT(QUOTES_ENGLISH),
	TMX_CONSTANT(QUOTES_DUTCH),
	TMX_CONSTANT(QUOTES_FRENCH),
	TMX_CONSTANT(QUOTES_GERMAN),
	TMX_CONSTANT(QUOTES_GERMAN_GUILLEMETS),
	TMX_CONSTANT(QUOTES_SPANISH),
	TMX_CONSTANT(QUOTES_SWEDISH),

	TMX_CONSTANT(LANGUAGE_EN),
	TMX_CONSTANT(LANGUAGE_ES),
	TMX_CONSTANT(LANGUAGE_DE),
	TMX_CONSTANT(LANGUAGE_FR),
	TMX_CONSTANT(LANGUAGE_NL),
	TMX_CONSTANT(LANGUAGE_SV),
	TMX_CONSTANT(LANGUAGE_HE),

	TMX_CONSTANT(MMD_OPTION_RANDOM_NOTE_ID),
	TMX_CONSTANT(MMD_OPTION_RANDOM_HEADER_ID),
	TMX_CONSTANT(MMD_OPTION_COMPATIBILITY),
	TMX_CONSTANT(MMD_OPTION_CRITIC_ACCEPT),
	TMX_CONSTANT(MMD_OPTION_CRITIC_REJECT),
	TMX_CONSTANT(MMD_OPTION_COMPLETE),
	TMX_CONSTANT(MMD_OPTION_SNIPPET),

	TMX_CONSTANT(MMD_OUT_FORMAT_MASK),
	TMX_CONSTANT(MMD_SMART_QUOTE_MASK),
	TMX_CONSTANT(MMD_LANGUAGE_MASK),

	{ NULL, 0 }
};

void tmx_initialize(void) {
	mmd_initialize();
}

char * tmx_version(void) {
	return mmd_version();
}

/*
	No search path or source path, so the library cannot transclude
	files, and no failed_path, which only transclusion reports.
*/
char * tmx_convert(const char * text, size_t len, unsigned long options, size_t * out_len) {
	return mmd_process_str_len_to_str(text, len, out_len, (uint32_t) options, NULL, NULL, NULL);
}

void tmx_free(char * p) {
	free(p);
}
