/*
	The only code that calls libMultiMarkdown (MultiMarkdown 6). See
	mmd6_shim.h for why this file must not include perl.h.
*/

#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

#include "mmd6/libMultiMarkdown.h"
#include "mmd6/d_string.h"
#include "mmd6/i18n.h"
#include "mmd6/mmd.h"
#include "mmd6_shim.h"

#define TMX_CONSTANT(name) { #name, (unsigned long) (name) }

const tmx_constant tmx6_constants[] = {
	TMX_CONSTANT(FORMAT_HTML),
	TMX_CONSTANT(FORMAT_MMD),

	TMX_CONSTANT(ENGLISH),
	TMX_CONSTANT(DUTCH),
	TMX_CONSTANT(FRENCH),
	TMX_CONSTANT(GERMAN),
	TMX_CONSTANT(GERMANGUILL),
	TMX_CONSTANT(SPANISH),
	TMX_CONSTANT(SWEDISH),

	TMX_CONSTANT(LC_EN),
	TMX_CONSTANT(LC_ES),
	TMX_CONSTANT(LC_DE),
	TMX_CONSTANT(LC_FR),
	TMX_CONSTANT(LC_NL),
	TMX_CONSTANT(LC_SV),
	TMX_CONSTANT(LC_HE),

	TMX_CONSTANT(EXT_COMPATIBILITY),
	TMX_CONSTANT(EXT_COMPLETE),
	TMX_CONSTANT(EXT_SNIPPET),
	TMX_CONSTANT(EXT_SMART),
	TMX_CONSTANT(EXT_NOTES),
	TMX_CONSTANT(EXT_NO_LABELS),
	TMX_CONSTANT(EXT_NO_METADATA),
	TMX_CONSTANT(EXT_OBFUSCATE),
	TMX_CONSTANT(EXT_CRITIC),
	TMX_CONSTANT(EXT_CRITIC_ACCEPT),
	TMX_CONSTANT(EXT_CRITIC_REJECT),
	TMX_CONSTANT(EXT_RANDOM_FOOT),
	TMX_CONSTANT(EXT_RANDOM_LABELS),

	{ NULL, 0 }
};

char * tmx6_version(void) {
	return mmd_version();
}

/*
	This never transcludes: only the multimarkdown program calls the
	library's transclusion code. Like that program, this accepts or
	rejects block-level CriticMarkup before converting, and the
	extensions handle the rest.

	This is upstream's mmd_d_string_convert_to_data, which is the only
	conversion that handles FORMAT_MMD, with one change: the library
	only takes a language, which also picks the smart quote style, so
	this sets the quote style on the engine afterward. Metadata in the
	document can still change either one. With no directory, it can't
	write the formats that need one, but this module doesn't offer
	those.
*/
char * tmx6_convert(const char * text, size_t len, unsigned long extensions,
	short format, short quotes, short language, int critic, size_t * out_len) {
	DString * source = d_string_new("");
	DString * result;
	mmd_engine * e;
	char * out = NULL;

	d_string_append_c_array(source, text, len);

	if ( critic > 0 ) {
		mmd_critic_markup_accept(source);
	}
	else if ( critic < 0 ) {
		mmd_critic_markup_reject(source);
	}

	e = mmd_engine_create_with_dstring(source, extensions);
	mmd_engine_set_language(e, language);
	e->quotes_lang = quotes;

	result = mmd_engine_convert_to_data(e, format, NULL);

	/* The engine doesn't own source, so free it here. */
	mmd_engine_free(e, false);
	d_string_free(source, true);

	if ( result != NULL ) {
		*out_len = result->currentStringLength;
		out = d_string_free(result, false);
	}

	return out;
}

void tmx6_free(char * p) {
	free(p);
}
