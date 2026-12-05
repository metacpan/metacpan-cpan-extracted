/*
 * Demo.xs - the XS surface of Games::TF2::Demo and Games::TF2::Server over
 * libtfdemo's C API.
 *
 * Copyright 2026 davenonymous
 * SPDX-License-Identifier: Artistic-1.0-Perl OR GPL-1.0-or-later
 *
 * Only tfdemo.h and tfnet.h are used, never the C++ API. A demo's handle is
 * a Games::TF2::Demo::_Parser, a connection's a Games::TF2::Server::_Connection
 * (a subclass, for the state readers): a blessed reference to the address
 * of a demo_parser. Everything a callback or a poll gets is copied into
 * Perl values at once: the C API's pointers are valid only during the
 * callback or until the next poll. What the reading functions between
 * steps or polls return (game state, summary, players, string tables,
 * server info) is copied into plain hashes and arrays, which the Perl
 * classes wrap.
 *
 * The callbacks run inside libtfdemo's C++ frames, which a Perl die must
 * never unwind: every Perl call made there runs under G_EVAL, and the
 * first exception of a frame is kept until tfdemo_step returns. From then
 * on the frame's callbacks return at once, and the exception is thrown
 * again once the frame is done.
 */
#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include "tfdemo.h"
#include "tfnet.h"

#define PARSER_CLASS "Games::TF2::Demo::_Parser"
#define CONNECTION_CLASS "Games::TF2::Server::_Connection"
#define ERROR_CLASS "Games::TF2::Demo::Error"
#define VECTOR_CLASS "Games::TF2::Demo::Vector"
#define CHAT_CLASS "Games::TF2::Demo::Chat"
#define ITEM_CLASS(name) "Games::TF2::Demo::Item::" name

/* The most constructor arguments an item takes, as key and value. */
#define MAX_ITEM_ARGUMENTS 32

typedef struct {
	/* A demo's parser, NULL for a connection. */
	tfdemo_parser *parser;
	/* A connection, NULL for a demo. */
	tfnet_connection *connection;
	/* What the state readers read: the parser, or the connection's view. */
	const tfdemo_parser *state;
	/* Per class id: [ the class name as bytes, the props hash key of each flat property ]. */
	AV *class_keys;
	/* True while step or run handles frames: a handler must not call them. */
	int stepping;
} demo_parser;

/* What the callbacks of a step share. */
typedef struct {
	demo_parser *demo;
	SV *handler;
	/* The first exception of the frame, NULL while there is none. */
	SV *error;
} frame_context;

static const char *const CHANGE_KINDS[] = {"created", "entered", "updated", "left", "deleted"};

/* ---------------------------------------------------------------- strings */

/*
 * The length of the well-formed UTF-8 sequence at `at`, 0 for none: the
 * rule of the tfdemo tool's JsonWriter::value (tools/tfdemo/json.cpp), so
 * that a string reads the same in Perl as in the tool's JSON.
 */
static STRLEN utf8_sequence_length(const U8 *text, STRLEN size, STRLEN at) {
	static const U32 minimum[5] = {0, 0, 0x80, 0x800, 0x10000};
	const U8 lead = text[at];
	STRLEN length;
	STRLEN i;
	U32 code;

	if (lead < 0x80) return 1;
	if ((lead & 0xE0) == 0xC0) {
		length = 2;
		code = lead & 0x1F;
	} else if ((lead & 0xF0) == 0xE0) {
		length = 3;
		code = lead & 0x0F;
	} else if ((lead & 0xF8) == 0xF0) {
		length = 4;
		code = lead & 0x07;
	} else {
		return 0;
	}
	if (at + length > size) return 0;
	for (i = 1; i < length; ++i) {
		if ((text[at + i] & 0xC0) != 0x80) return 0;
		code = (code << 6) | (text[at + i] & 0x3F);
	}
	if (code < minimum[length] || code > 0x10FFFF || (code >= 0xD800 && code <= 0xDFFF)) return 0;
	return length;
}

/* A string of a demo as a Perl character string: UTF-8 decoded, each byte
 * that starts no well-formed sequence replaced by U+FFFD. NULL is undef. */
static SV *new_demo_string(pTHX_ const char *text, STRLEN size) {
	static const char replacement[] = "\xEF\xBF\xBD";
	const U8 *bytes = (const U8 *)text;
	SV *string;
	STRLEN at = 0;

	if (!text) return newSV(0);
	string = newSV(size + 1);
	sv_setpvs(string, "");
	while (at < size) {
		STRLEN length = utf8_sequence_length(bytes, size, at);
		if (length == 0) {
			sv_catpvn(string, replacement, sizeof(replacement) - 1);
			++at;
			continue;
		}
		sv_catpvn(string, text + at, length);
		at += length;
	}
	SvUTF8_on(string);
	return string;
}

static SV *new_demo_cstring(pTHX_ const char *text) {
	return new_demo_string(aTHX_ text, text ? strlen(text) : 0);
}

static SV *new_int64(pTHX_ int64_t value) {
#if IVSIZE >= 8
	return newSViv((IV)value);
#else
	if (value >= IV_MIN && value <= IV_MAX) return newSViv((IV)value);
	return newSVnv((NV)value);
#endif
}

/* ------------------------------------------------------------------ errors */

/* Pushes Games::TF2::Demo::Error, the status and a message (mortal). */
static void push_status(pTHX_ tfdemo_status status, SV *message) {
	dSP;
	PUSHMARK(SP);
	EXTEND(SP, 3);
	PUSHs(sv_2mortal(newSVpvs(ERROR_CLASS)));
	PUSHs(sv_2mortal(newSViv((IV)status)));
	PUSHs(message);
	PUTBACK;
}

/* Throws the Games::TF2::Demo::Error of a status with a message (mortal);
 * outside callbacks only. */
static void throw_status_message(pTHX_ tfdemo_status status, SV *message) {
	push_status(aTHX_ status, message);
	call_method("throw_status", G_DISCARD | G_VOID);
	croak("%s->throw_status returned", ERROR_CLASS);
}

/* Throws the Games::TF2::Demo::Error of a failed call; outside callbacks only. */
static void throw_status(pTHX_ tfdemo_status status) {
	throw_status_message(aTHX_ status, sv_2mortal(new_demo_cstring(aTHX_ tfdemo_last_error())));
}

/* Throws a Games::TF2::Demo::Error of this binding's own; outside callbacks only. */
static void throw_message(pTHX_ tfdemo_status status, const char *message) {
	throw_status_message(aTHX_ status, sv_2mortal(newSVpv(message, 0)));
}

/* Keeps $@ as the frame's exception unless an earlier one is kept. */
static void keep_exception(pTHX_ frame_context *frame) {
	if (!frame->error) frame->error = newSVsv(ERRSV);
}

/* Keeps the Games::TF2::Demo::Error of a failed call as the frame's exception. */
static void keep_status(pTHX_ frame_context *frame, tfdemo_status status) {
	if (frame->error) return;
	ENTER;
	SAVETMPS;
	push_status(aTHX_ status, sv_2mortal(new_demo_cstring(aTHX_ tfdemo_last_error())));
	call_method("throw_status", G_DISCARD | G_VOID | G_EVAL);
	keep_exception(aTHX_ frame);
	FREETMPS;
	LEAVE;
}

/* ----------------------------------------------------------------- objects */

/*
 * CLASS->new(arguments), each argument a new SV this function owns. NULL,
 * with the exception kept, when the constructor dies or an exception was
 * kept before.
 */
static SV *construct(pTHX_ frame_context *frame, const char *class_name, SV **arguments, int count) {
	SV *object = NULL;
	SV *result;
	int i;

	if (frame->error) {
		for (i = 0; i < count; ++i) SvREFCNT_dec(arguments[i]);
		return NULL;
	}
	{
		dSP;
		ENTER;
		SAVETMPS;
		PUSHMARK(SP);
		EXTEND(SP, count + 1);
		PUSHs(sv_2mortal(newSVpv(class_name, 0)));
		for (i = 0; i < count; ++i) PUSHs(sv_2mortal(arguments[i]));
		PUTBACK;
		call_method("new", G_SCALAR | G_EVAL);
		SPAGAIN;
		result = POPs;
		if (SvTRUE(ERRSV)) {
			keep_exception(aTHX_ frame);
		} else {
			object = newSVsv(result);
		}
		PUTBACK;
		FREETMPS;
		LEAVE;
	}
	return object;
}

/* A Games::TF2::Demo::Vector; undef when it cannot be made. */
static SV *new_vector(pTHX_ frame_context *frame, float x, float y, float z) {
	SV *arguments[6];
	SV *vector;

	arguments[0] = newSVpvs("x");
	arguments[1] = newSVnv((NV)x);
	arguments[2] = newSVpvs("y");
	arguments[3] = newSVnv((NV)y);
	arguments[4] = newSVpvs("z");
	arguments[5] = newSVnv((NV)z);
	vector = construct(aTHX_ frame, VECTOR_CLASS, arguments, 6);
	return vector ? vector : newSV(0);
}

/* ----------------------------------------------------------- property values */

/* The Perl value of a property that is no array: a scalar or a Vector. A
 * VECTOR_XY property becomes a Vector with z 0. */
static SV *new_scalar_value(pTHX_ frame_context *frame, const tfdemo_prop_value *value) {
	switch (value->type) {
	case TFDEMO_PROP_INT: return new_int64(aTHX_ value->int_value);
	case TFDEMO_PROP_FLOAT: return newSVnv((NV)value->float_value);
	case TFDEMO_PROP_VECTOR:
		return new_vector(aTHX_ frame, value->vector[0], value->vector[1], value->vector[2]);
	case TFDEMO_PROP_VECTOR_XY: return new_vector(aTHX_ frame, value->vector[0], value->vector[1], 0.0f);
	case TFDEMO_PROP_STRING: return new_demo_string(aTHX_ value->string_value, value->string_length);
	case TFDEMO_PROP_UNSET:
	case TFDEMO_PROP_ARRAY:
	default: return newSV(0);
	}
}

/* Reads an element of an array property of an entity or a temp entity. */
typedef tfdemo_status (*element_reader)(const void *owner, int32_t prop, size_t element, tfdemo_prop_value *out);

static tfdemo_status read_entity_element(const void *owner, int32_t prop, size_t element, tfdemo_prop_value *out) {
	return tfdemo_entity_prop_element((const tfdemo_entity *)owner, prop, element, out);
}

static tfdemo_status read_temp_entity_element(const void *owner, int32_t prop, size_t element, tfdemo_prop_value *out) {
	return tfdemo_temp_entity_prop_element((const tfdemo_temp_entity *)owner, prop, element, out);
}

/* The Perl value of a property: an array becomes an array reference of
 * its elements' values. */
static SV *new_prop_value(pTHX_ frame_context *frame, const void *owner, element_reader read_element, int32_t prop,
	const tfdemo_prop_value *value) {
	AV *elements;
	size_t element;

	if (value->type != TFDEMO_PROP_ARRAY) return new_scalar_value(aTHX_ frame, value);
	elements = newAV();
	if (value->array_length > 0) av_extend(elements, (SSize_t)value->array_length - 1);
	for (element = 0; element < value->array_length; ++element) {
		tfdemo_prop_value element_value;
		const tfdemo_status status = read_element(owner, prop, element, &element_value);
		if (status != TFDEMO_OK) {
			keep_status(aTHX_ frame, status);
			break;
		}
		av_push(elements, new_scalar_value(aTHX_ frame, &element_value));
	}
	return newRV_noinc((SV *)elements);
}

/* A key that is unique among those `seen` so far: the first of a name is
 * the name, the later ones get "#2", "#3" and so on; decoded. */
static SV *new_unique_key(pTHX_ HV *seen, const char *name, STRLEN name_length) {
	SV **occurrences = hv_fetch(seen, name, (I32)name_length, 1);
	const IV occurrence = (SvOK(*occurrences) ? SvIV(*occurrences) : 0) + 1;
	SV *bytes;
	SV *key;
	STRLEN length;
	const char *text;

	sv_setiv(*occurrences, occurrence);
	if (occurrence == 1) return new_demo_string(aTHX_ name, name_length);
	bytes = newSVpvn(name, name_length);
	sv_catpvf(bytes, "#%" IVdf, occurrence);
	text = SvPV(bytes, length);
	key = new_demo_string(aTHX_ text, length);
	SvREFCNT_dec(bytes);
	return key;
}

/*
 * The props hash keys of a class, one per flat property: "table.prop",
 * decoded. A key that repeats within the class (animation layers, the
 * match and round scoreboard values) keeps it for its first property;
 * the later ones get "#2", "#3" and so on, in flat property order. Built
 * once per class and kept until the class at that id has another name or
 * number of properties (new data tables).
 */
static AV *class_keys(pTHX_ demo_parser *demo, int32_t class_id) {
	const char *class_name = tfdemo_class_name(demo->state, class_id);
	const int32_t prop_count = tfdemo_class_prop_count(demo->state, class_id);
	SV **cached = class_id >= 0 ? av_fetch(demo->class_keys, class_id, 0) : NULL;
	HV *seen;
	AV *keys;
	int32_t prop;

	if (class_id < 0 || !class_name) return NULL;
	if (cached && SvROK(*cached)) {
		AV *entry = (AV *)SvRV(*cached);
		SV **name = av_fetch(entry, 0, 0);
		if (av_len(entry) == prop_count && name && strEQ(SvPV_nolen(*name), class_name)) return entry;
	}
	keys = newAV();
	av_extend(keys, prop_count);
	av_push(keys, newSVpv(class_name, 0));
	seen = newHV();
	for (prop = 0; prop < prop_count; ++prop) {
		const char *table = tfdemo_class_prop_table(demo->state, class_id, prop);
		const char *name = tfdemo_class_prop_name(demo->state, class_id, prop);
		SV *table_and_name = newSVpvf("%s.%s", table ? table : "", name ? name : "");
		STRLEN length;
		const char *bytes = SvPV(table_and_name, length);

		av_push(keys, new_unique_key(aTHX_ seen, bytes, length));
		SvREFCNT_dec(table_and_name);
	}
	SvREFCNT_dec((SV *)seen);
	av_store(demo->class_keys, class_id, newRV_noinc((SV *)keys));
	return keys;
}

static SV *prop_key(pTHX_ AV *keys, int32_t prop) {
	SV **key = keys && prop >= 0 ? av_fetch(keys, prop + 1, 0) : NULL;
	return key ? *key : NULL;
}

/* Stores an entity's property under its key; one never sent is left out. */
static void store_entity_prop(pTHX_ frame_context *frame, HV *props, AV *keys, const tfdemo_entity *entity, int32_t prop) {
	SV *key = prop_key(aTHX_ keys, prop);
	tfdemo_prop_value value;
	const tfdemo_status status = tfdemo_entity_prop(entity, prop, &value);

	if (status != TFDEMO_OK) {
		keep_status(aTHX_ frame, status);
		return;
	}
	if (value.type == TFDEMO_PROP_UNSET || !key) return;
	(void)hv_store_ent(props, key, new_prop_value(aTHX_ frame, entity, read_entity_element, prop, &value), 0);
}

/* The properties an entity change sent, as a hash reference. */
static SV *new_changed_props(
	pTHX_ frame_context *frame, const tfdemo_entity *entity, const int32_t *changed, size_t changed_count) {
	AV *keys = class_keys(aTHX_ frame->demo, tfdemo_entity_class(entity));
	HV *props = newHV();
	size_t i;

	for (i = 0; i < changed_count && !frame->error; ++i) store_entity_prop(aTHX_ frame, props, keys, entity, changed[i]);
	return newRV_noinc((SV *)props);
}

/* Every property of an entity, as a hash reference. */
static SV *new_all_props(pTHX_ frame_context *frame, const tfdemo_entity *entity) {
	const int32_t class_id = tfdemo_entity_class(entity);
	const int32_t count = tfdemo_class_prop_count(frame->demo->state, class_id);
	AV *keys = class_keys(aTHX_ frame->demo, class_id);
	HV *props = newHV();
	int32_t prop;

	for (prop = 0; prop < count && !frame->error; ++prop) store_entity_prop(aTHX_ frame, props, keys, entity, prop);
	return newRV_noinc((SV *)props);
}

/* The props of a temp entity; one never sent is left out. */
static SV *new_temp_entity_props(pTHX_ frame_context *frame, const tfdemo_temp_entity *temp_entity) {
	const int32_t class_id = tfdemo_temp_entity_class(temp_entity);
	const int32_t count = tfdemo_class_prop_count(frame->demo->state, class_id);
	AV *keys = class_keys(aTHX_ frame->demo, class_id);
	HV *props = newHV();
	int32_t prop;

	for (prop = 0; prop < count && !frame->error; ++prop) {
		SV *key = prop_key(aTHX_ keys, prop);
		tfdemo_prop_value value;
		const tfdemo_status status = tfdemo_temp_entity_prop(temp_entity, prop, &value);

		if (status != TFDEMO_OK) {
			keep_status(aTHX_ frame, status);
			break;
		}
		if (value.type == TFDEMO_PROP_UNSET || !key) continue;
		(void)hv_store_ent(props, key, new_prop_value(aTHX_ frame, temp_entity, read_temp_entity_element, prop, &value), 0);
	}
	return newRV_noinc((SV *)props);
}

/* --------------------------------------------------------------- callbacks */

/* The constructor arguments of an item, as key and value. */
typedef struct {
	SV *values[MAX_ITEM_ARGUMENTS];
	int count;
} item_arguments;

/* MAX_ITEM_ARGUMENTS holds the largest item (a Sound: 13 keys and values).
 * Callbacks must not croak, so an argument beyond it is dropped. */
static void add_argument(pTHX_ item_arguments *arguments, const char *key, SV *value) {
	if (arguments->count + 2 > MAX_ITEM_ARGUMENTS) {
		SvREFCNT_dec(value);
		return;
	}
	arguments->values[arguments->count++] = newSVpv(key, 0);
	arguments->values[arguments->count++] = value;
}

static void add_ticks(pTHX_ item_arguments *arguments, const tfdemo_parser *parser) {
	add_argument(aTHX_ arguments, "demo_tick", newSViv((IV)tfdemo_demo_tick(parser)));
	add_argument(aTHX_ arguments, "server_tick", newSViv((IV)tfdemo_server_tick(parser)));
}

/* Makes the item and hands it to the handler's method. */
static void deliver(pTHX_ frame_context *frame, const char *method, const char *item_class, item_arguments *arguments) {
	SV *item = construct(aTHX_ frame, item_class, arguments->values, arguments->count);
	dSP;

	if (!item) return;
	ENTER;
	SAVETMPS;
	PUSHMARK(SP);
	EXTEND(SP, 2);
	PUSHs(frame->handler);
	PUSHs(sv_2mortal(item));
	PUTBACK;
	call_method(method, G_DISCARD | G_VOID | G_EVAL);
	if (SvTRUE(ERRSV)) keep_exception(aTHX_ frame);
	FREETMPS;
	LEAVE;
}

static void on_tick(void *user_data, const tfdemo_parser *parser) {
	dTHX;
	frame_context *frame = (frame_context *)user_data;
	item_arguments arguments = {{0}, 0};

	if (frame->error) return;
	add_ticks(aTHX_ &arguments, parser);
	deliver(aTHX_ frame, "on_tick", ITEM_CLASS("Tick"), &arguments);
}

static void on_game_event(void *user_data, const tfdemo_parser *parser, const tfdemo_game_event *event) {
	dTHX;
	frame_context *frame = (frame_context *)user_data;
	item_arguments arguments = {{0}, 0};
	HV *values;
	HV *seen;
	size_t key;

	if (frame->error) return;
	values = newHV();
	seen = newHV();
	for (key = 0; key < tfdemo_event_key_count(event); ++key) {
		const char *name = tfdemo_event_key_name(event, key);
		SV *key_sv = new_unique_key(aTHX_ seen, name ? name : "", name ? strlen(name) : 0);
		SV *value;
		switch (tfdemo_event_key_type(event, key)) {
		case TFDEMO_EVENT_STRING: value = new_demo_cstring(aTHX_ tfdemo_event_string_at(event, key)); break;
		case TFDEMO_EVENT_FLOAT: value = newSVnv((NV)tfdemo_event_float_at(event, key, 0.0f)); break;
		default: value = newSViv((IV)tfdemo_event_int_at(event, key, 0)); break;
		}
		(void)hv_store_ent(values, key_sv, value, 0);
		SvREFCNT_dec(key_sv);
	}
	SvREFCNT_dec((SV *)seen);
	add_ticks(aTHX_ &arguments, parser);
	add_argument(aTHX_ &arguments, "name", new_demo_cstring(aTHX_ tfdemo_event_name(event)));
	add_argument(aTHX_ &arguments, "id", newSViv((IV)tfdemo_event_id(event)));
	add_argument(aTHX_ &arguments, "values", newRV_noinc((SV *)values));
	deliver(aTHX_ frame, "on_game_event", ITEM_CLASS("GameEvent"), &arguments);
}

/* The chat line of a user message as a Games::TF2::Demo::Chat, undef for
 * any other message. */
static SV *new_chat(pTHX_ frame_context *frame, const tfdemo_user_message *message) {
	tfdemo_chat chat;
	SV *arguments[8];
	SV *object;

	if (tfdemo_user_message_chat(message, &chat) != TFDEMO_OK) return newSV(0);
	arguments[0] = newSVpvs("kind");
	arguments[1] = new_demo_cstring(aTHX_ chat.kind);
	arguments[2] = newSVpvs("client");
	arguments[3] = newSViv((IV)chat.client);
	arguments[4] = newSVpvs("from");
	arguments[5] = new_demo_cstring(aTHX_ chat.sender);
	arguments[6] = newSVpvs("text");
	arguments[7] = new_demo_cstring(aTHX_ chat.text);
	object = construct(aTHX_ frame, CHAT_CLASS, arguments, 8);
	return object ? object : newSV(0);
}

static void on_user_message(void *user_data, const tfdemo_parser *parser, const tfdemo_user_message *message) {
	dTHX;
	frame_context *frame = (frame_context *)user_data;
	item_arguments arguments = {{0}, 0};
	size_t bytes = 0;
	size_t bits = 0;
	const uint8_t *data;

	if (frame->error) return;
	data = tfdemo_user_message_data(message, &bytes, &bits);
	add_ticks(aTHX_ &arguments, parser);
	add_argument(aTHX_ &arguments, "type", newSViv((IV)tfdemo_user_message_type(message)));
	add_argument(aTHX_ &arguments, "name", new_demo_cstring(aTHX_ tfdemo_user_message_name(message)));
	add_argument(aTHX_ &arguments, "data", data ? newSVpvn((const char *)data, bytes) : newSVpvs(""));
	add_argument(aTHX_ &arguments, "bits", newSVuv((UV)bits));
	add_argument(aTHX_ &arguments, "chat", new_chat(aTHX_ frame, message));
	deliver(aTHX_ frame, "on_user_message", ITEM_CLASS("UserMessage"), &arguments);
}

static void on_entity(void *user_data, const tfdemo_parser *parser, const tfdemo_entity *entity,
	tfdemo_entity_change change, const int32_t *changed, size_t changed_count) {
	dTHX;
	frame_context *frame = (frame_context *)user_data;
	item_arguments arguments = {{0}, 0};
	const char *kind = (unsigned)change < sizeof(CHANGE_KINDS) / sizeof(CHANGE_KINDS[0]) ? CHANGE_KINDS[change] : "";

	if (frame->error) return;
	add_ticks(aTHX_ &arguments, parser);
	add_argument(aTHX_ &arguments, "index", newSViv((IV)tfdemo_entity_index(entity)));
	add_argument(aTHX_ &arguments, "serial", newSViv((IV)tfdemo_entity_serial(entity)));
	add_argument(aTHX_ &arguments, "class_name",
		new_demo_cstring(aTHX_ tfdemo_class_name(parser, tfdemo_entity_class(entity))));
	add_argument(aTHX_ &arguments, "change", newSVpv(kind, 0));
	add_argument(aTHX_ &arguments, "props", new_changed_props(aTHX_ frame, entity, changed, changed_count));
	deliver(aTHX_ frame, "on_entity", ITEM_CLASS("EntityChange"), &arguments);
}

static void on_temp_entity(void *user_data, const tfdemo_parser *parser, const tfdemo_temp_entity *temp_entity) {
	dTHX;
	frame_context *frame = (frame_context *)user_data;
	item_arguments arguments = {{0}, 0};

	if (frame->error) return;
	add_ticks(aTHX_ &arguments, parser);
	add_argument(aTHX_ &arguments, "class_name",
		new_demo_cstring(aTHX_ tfdemo_class_name(parser, tfdemo_temp_entity_class(temp_entity))));
	add_argument(aTHX_ &arguments, "delay", newSVnv((NV)tfdemo_temp_entity_delay(temp_entity)));
	add_argument(aTHX_ &arguments, "props", new_temp_entity_props(aTHX_ frame, temp_entity));
	deliver(aTHX_ frame, "on_temp_entity", ITEM_CLASS("TempEntity"), &arguments);
}

static void on_string_table_changed(
	void *user_data, const tfdemo_parser *parser, int32_t table_id, int32_t index, int added) {
	dTHX;
	frame_context *frame = (frame_context *)user_data;
	item_arguments arguments = {{0}, 0};

	if (frame->error) return;
	add_ticks(aTHX_ &arguments, parser);
	add_argument(aTHX_ &arguments, "table_id", newSViv((IV)table_id));
	add_argument(aTHX_ &arguments, "table", new_demo_cstring(aTHX_ tfdemo_string_table_name(parser, table_id)));
	add_argument(aTHX_ &arguments, "index", newSViv((IV)index));
	add_argument(aTHX_ &arguments, "added", newSViv(added ? 1 : 0));
	deliver(aTHX_ frame, "on_string_table_changed", ITEM_CLASS("StringTableChange"), &arguments);
}

static void on_console_command(void *user_data, const tfdemo_parser *parser, const char *command) {
	dTHX;
	frame_context *frame = (frame_context *)user_data;
	item_arguments arguments = {{0}, 0};

	if (frame->error) return;
	add_ticks(aTHX_ &arguments, parser);
	add_argument(aTHX_ &arguments, "command", new_demo_cstring(aTHX_ command));
	deliver(aTHX_ frame, "on_console_command", ITEM_CLASS("ConsoleCommand"), &arguments);
}

static void on_sound(void *user_data, const tfdemo_parser *parser, const tfdemo_sound *sound) {
	dTHX;
	frame_context *frame = (frame_context *)user_data;
	item_arguments arguments = {{0}, 0};

	if (frame->error) return;
	add_ticks(aTHX_ &arguments, parser);
	add_argument(aTHX_ &arguments, "entity_index", newSViv((IV)sound->entity_index));
	add_argument(aTHX_ &arguments, "sound_index", newSViv((IV)sound->sound_index));
	add_argument(aTHX_ &arguments, "name", new_demo_cstring(aTHX_ sound->name));
	add_argument(aTHX_ &arguments, "flags", newSVuv((UV)sound->flags));
	add_argument(aTHX_ &arguments, "channel", newSViv((IV)sound->channel));
	add_argument(aTHX_ &arguments, "volume", newSVnv((NV)sound->volume));
	add_argument(aTHX_ &arguments, "sound_level", newSViv((IV)sound->sound_level));
	add_argument(aTHX_ &arguments, "pitch", newSViv((IV)sound->pitch));
	add_argument(aTHX_ &arguments, "delay", newSVnv((NV)sound->delay));
	add_argument(aTHX_ &arguments, "origin", new_vector(aTHX_ frame, sound->origin[0], sound->origin[1], sound->origin[2]));
	add_argument(aTHX_ &arguments, "speaker_entity", newSViv((IV)sound->speaker_entity));
	deliver(aTHX_ frame, "on_sound", ITEM_CLASS("Sound"), &arguments);
}

static void on_message(void *user_data, const tfdemo_parser *parser, int32_t type, size_t bit_offset, size_t bit_length) {
	dTHX;
	frame_context *frame = (frame_context *)user_data;
	item_arguments arguments = {{0}, 0};

	if (frame->error) return;
	add_ticks(aTHX_ &arguments, parser);
	add_argument(aTHX_ &arguments, "type", newSViv((IV)type));
	add_argument(aTHX_ &arguments, "name", new_demo_cstring(aTHX_ tfdemo_message_type_name(type)));
	add_argument(aTHX_ &arguments, "bit_offset", newSVuv((UV)bit_offset));
	add_argument(aTHX_ &arguments, "bit_length", newSVuv((UV)bit_length));
	deliver(aTHX_ frame, "on_message", ITEM_CLASS("Message"), &arguments);
}

/* True when the handler's class has the method (AUTOLOAD not counted). */
static int implements(pTHX_ HV *stash, const char *method) {
	return gv_fetchmethod_autoload(stash, method, FALSE) != NULL;
}

/* The handler methods in the order of their bits in a wiring mask; on_message
 * is set on the parser (tfdemo_set_on_message), the others in tfdemo_callbacks. */
static const char *const CALLBACK_METHODS[] = {"on_tick", "on_game_event", "on_user_message", "on_entity",
	"on_temp_entity", "on_string_table_changed", "on_console_command", "on_sound", "on_message"};
#define CALLBACK_COUNT (sizeof(CALLBACK_METHODS) / sizeof(CALLBACK_METHODS[0]))
#define ON_MESSAGE_BIT (1u << 8)

/* The bits of the methods in `mask` the handler implements; a callback
 * without a method stays unwired and costs nothing. */
static unsigned wired_mask(pTHX_ SV *handler, unsigned mask) {
	HV *stash;
	unsigned wired = 0;
	size_t i;

	if (!mask) return 0;
	stash = SvSTASH(SvRV(handler));
	for (i = 0; i < CALLBACK_COUNT; ++i) {
		if ((mask & (1u << i)) && implements(aTHX_ stash, CALLBACK_METHODS[i])) wired |= 1u << i;
	}
	return wired;
}

static tfdemo_callbacks wired_callbacks(frame_context *frame, unsigned wired) {
	tfdemo_callbacks callbacks;

	Zero(&callbacks, 1, tfdemo_callbacks);
	callbacks.user_data = frame;
	if (wired & (1u << 0)) callbacks.on_tick = on_tick;
	if (wired & (1u << 1)) callbacks.on_game_event = on_game_event;
	if (wired & (1u << 2)) callbacks.on_user_message = on_user_message;
	if (wired & (1u << 3)) callbacks.on_entity = on_entity;
	if (wired & (1u << 4)) callbacks.on_temp_entity = on_temp_entity;
	if (wired & (1u << 5)) callbacks.on_string_table_changed = on_string_table_changed;
	if (wired & (1u << 6)) callbacks.on_console_command = on_console_command;
	if (wired & (1u << 7)) callbacks.on_sound = on_sound;
	return callbacks;
}

/*
 * Handles one frame, or every frame up to the end, calling the handler's
 * methods of `mask` it implements (no handler: mask 0). A handler's
 * exception ends the frame's callbacks and is thrown once the frame is
 * done, before a failure of the library in the same frame. Returns true
 * while frames follow.
 */
static int handle_frames(pTHX_ demo_parser *demo, SV *handler, unsigned mask, int to_the_end) {
	frame_context frame;
	tfdemo_callbacks callbacks;
	tfdemo_status status;
	unsigned wired;
	int more = 0;

	if (!demo->parser) throw_message(aTHX_ TFDEMO_ERROR_STATE, "Games::TF2::Demo: a connection has no frames to step through");
	if (demo->stepping) throw_message(aTHX_ TFDEMO_ERROR_STATE, "Games::TF2::Demo: step and run cannot be called from a handler");
	if (mask && (!SvROK(handler) || !SvOBJECT(SvRV(handler)))) throw_message(aTHX_ TFDEMO_ERROR_ARGUMENT, "Games::TF2::Demo: the handler must be an object");
	frame.demo = demo;
	frame.handler = handler;
	frame.error = NULL;
	wired = wired_mask(aTHX_ handler, mask);
	callbacks = wired_callbacks(&frame, wired);
	if (wired & ON_MESSAGE_BIT) (void)tfdemo_set_on_message(demo->parser, on_message, &frame);
	demo->stepping = 1;
	do {
		status = tfdemo_step(demo->parser, &callbacks, &more);
	} while (to_the_end && status == TFDEMO_OK && more && !frame.error);
	demo->stepping = 0;
	if (wired & ON_MESSAGE_BIT) {
		/* Kept before tfdemo_set_on_message clears tfdemo_last_error. */
		SV *message = status == TFDEMO_OK ? NULL : sv_2mortal(new_demo_cstring(aTHX_ tfdemo_last_error()));
		(void)tfdemo_set_on_message(demo->parser, NULL, NULL);
		if (frame.error) croak_sv(sv_2mortal(frame.error));
		if (message) throw_status_message(aTHX_ status, message);
	}
	if (frame.error) croak_sv(sv_2mortal(frame.error));
	if (status != TFDEMO_OK) throw_status(aTHX_ status);
	return more;
}

/* ------------------------------------------------------------------ handles */

static demo_parser *demo_of(pTHX_ SV *self) {
	if (!sv_isobject(self) || !sv_derived_from(self, PARSER_CLASS)) croak("Games::TF2::Demo: not a " PARSER_CLASS);
	return INT2PTR(demo_parser *, SvIV(SvRV(self)));
}

/* A handle of a demo's parser or of a connection (the other NULL). */
static SV *new_handle(pTHX_ const char *class_name, tfdemo_parser *parser, tfnet_connection *connection) {
	demo_parser *demo;
	SV *handle;

	Newxz(demo, 1, demo_parser);
	demo->parser = parser;
	demo->connection = connection;
	demo->state = parser ? parser : tfnet_state(connection);
	demo->class_keys = newAV();
	handle = newSV(0);
	sv_setref_pv(handle, class_name, (void *)demo);
	return handle;
}

static tfdemo_options options_of(int entities, int temp_entities, int sounds, int summary) {
	tfdemo_options options = tfdemo_default_options();
	options.entities = entities ? 1 : 0;
	options.temp_entities = temp_entities ? 1 : 0;
	options.sounds = sounds ? 1 : 0;
	options.summary = summary ? 1 : 0;
	return options;
}

static void store(pTHX_ HV *hash, const char *key, SV *value) {
	(void)hv_store(hash, key, (I32)strlen(key), value, 0);
}

/* ---------------------------------------------------------------- snapshots */

#define STORE_IV(hash, object, field) store(aTHX_ (hash), #field, newSViv((IV)(object)->field))
#define STORE_UV(hash, object, field) store(aTHX_ (hash), #field, newSVuv((UV)(object)->field))
#define STORE_NV(hash, object, field) store(aTHX_ (hash), #field, newSVnv((NV)(object)->field))
#define STORE_BOOL(hash, object, field) store(aTHX_ (hash), #field, newSViv((object)->field ? 1 : 0))
#define STORE_STRING(hash, object, field) store(aTHX_ (hash), #field, new_demo_cstring(aTHX_ (object)->field))
#define STORE_VECTOR(frame, hash, object, field) \
	store(aTHX_ (hash), #field, new_vector(aTHX_ (frame), (object)->field[0], (object)->field[1], (object)->field[2]))

static SV *hash_ref(pTHX_ HV *hash) {
	return newRV_noinc((SV *)hash);
}

static SV *new_player_info(pTHX_ const tfdemo_player_info *player) {
	HV *fields = newHV();
	STORE_IV(fields, player, entity_index);
	STORE_IV(fields, player, user_id);
	STORE_STRING(fields, player, name);
	STORE_STRING(fields, player, steam_id);
	STORE_BOOL(fields, player, is_bot);
	STORE_BOOL(fields, player, is_hltv);
	return hash_ref(aTHX_ fields);
}

/* A player lookup: the player's fields, undef for an unknown player
 * (TFDEMO_ERROR_STATE); another failure is thrown. */
static SV *player_or_undef(pTHX_ tfdemo_status status, const tfdemo_player_info *player) {
	if (status == TFDEMO_ERROR_STATE) return newSV(0);
	if (status != TFDEMO_OK) throw_status(aTHX_ status);
	return new_player_info(aTHX_ player);
}

static SV *new_player_state(pTHX_ frame_context *frame, const tfdemo_player_state *player) {
	HV *fields = newHV();
	AV *conditions = newAV();
	size_t i;

	for (i = 0; i < sizeof(player->conditions) / sizeof(player->conditions[0]); ++i) av_push(conditions, newSVuv((UV)player->conditions[i]));
	STORE_IV(fields, player, entity_index);
	STORE_IV(fields, player, user_id);
	STORE_STRING(fields, player, name);
	STORE_STRING(fields, player, steam_id);
	STORE_IV(fields, player, team);
	STORE_IV(fields, player, player_class);
	STORE_BOOL(fields, player, alive);
	STORE_BOOL(fields, player, in_pvs);
	STORE_IV(fields, player, health);
	STORE_IV(fields, player, max_health);
	STORE_VECTOR(frame, fields, player, origin);
	STORE_NV(fields, player, pitch);
	STORE_NV(fields, player, yaw);
	STORE_NV(fields, player, ubercharge);
	STORE_NV(fields, player, cloak);
	store(aTHX_ fields, "conditions", newRV_noinc((SV *)conditions));
	STORE_IV(fields, player, ping);
	STORE_IV(fields, player, score);
	STORE_IV(fields, player, deaths);
	STORE_IV(fields, player, damage);
	return hash_ref(aTHX_ fields);
}

static SV *new_building_state(pTHX_ frame_context *frame, const tfdemo_building_state *building) {
	HV *fields = newHV();
	STORE_IV(fields, building, entity_index);
	STORE_IV(fields, building, kind);
	STORE_IV(fields, building, team);
	STORE_IV(fields, building, builder);
	STORE_IV(fields, building, level);
	STORE_IV(fields, building, health);
	STORE_IV(fields, building, max_health);
	STORE_VECTOR(frame, fields, building, origin);
	STORE_NV(fields, building, yaw);
	STORE_BOOL(fields, building, under_construction);
	STORE_NV(fields, building, construction);
	STORE_BOOL(fields, building, sapped);
	STORE_BOOL(fields, building, mini);
	return hash_ref(aTHX_ fields);
}

static SV *new_projectile_state(pTHX_ frame_context *frame, const tfdemo_projectile_state *projectile) {
	HV *fields = newHV();
	STORE_IV(fields, projectile, entity_index);
	STORE_STRING(fields, projectile, class_name);
	STORE_IV(fields, projectile, kind);
	STORE_IV(fields, projectile, team);
	STORE_VECTOR(frame, fields, projectile, origin);
	STORE_VECTOR(frame, fields, projectile, angles);
	STORE_VECTOR(frame, fields, projectile, initial_velocity);
	STORE_BOOL(fields, projectile, critical);
	STORE_IV(fields, projectile, deflected);
	STORE_IV(fields, projectile, launcher);
	STORE_IV(fields, projectile, owner);
	return hash_ref(aTHX_ fields);
}

static SV *new_control_point_state(pTHX_ frame_context *frame, const tfdemo_control_point_state *point) {
	HV *fields = newHV();
	STORE_IV(fields, point, index);
	STORE_IV(fields, point, owner);
	STORE_IV(fields, point, capping_team);
	STORE_NV(fields, point, progress);
	STORE_BOOL(fields, point, locked);
	STORE_BOOL(fields, point, visible);
	STORE_IV(fields, point, cappers);
	STORE_VECTOR(frame, fields, point, position);
	return hash_ref(aTHX_ fields);
}

static SV *new_cart_state(pTHX_ frame_context *frame, const tfdemo_cart_state *cart) {
	HV *fields = newHV();
	STORE_IV(fields, cart, entity_index);
	STORE_IV(fields, cart, team);
	STORE_NV(fields, cart, progress);
	STORE_IV(fields, cart, speed_level);
	STORE_IV(fields, cart, cappers);
	STORE_NV(fields, cart, recede_time);
	STORE_VECTOR(frame, fields, cart, origin);
	return hash_ref(aTHX_ fields);
}

/* Each list of a game state: its count, its getter and the hash of an element. */
#define GAME_STATE_LIST(fields, name, state, frame, kind, count_of, get, make) \
	do { \
		AV *list = newAV(); \
		size_t index; \
		store(aTHX_ (fields), (name), newRV_noinc((SV *)list)); \
		for (index = 0; index < count_of(state) && status == TFDEMO_OK; ++index) { \
			kind element; \
			status = get((state), index, &element); \
			if (status == TFDEMO_OK) av_push(list, make(aTHX_ (frame), &element)); \
		} \
	} while (0)

/* The game state now, as a hash reference of plain values and Vectors. */
static SV *new_game_state(pTHX_ demo_parser *demo) {
	frame_context frame = {demo, NULL, NULL};
	tfdemo_game_state *state = NULL;
	tfdemo_status status = tfdemo_read_game_state(demo->state, &state);
	HV *fields;
	float min[3];
	float max[3];

	if (status != TFDEMO_OK) throw_status(aTHX_ status);
	fields = (HV *)sv_2mortal((SV *)newHV());
	status = tfdemo_game_state_world(state, min, max);
	store(aTHX_ fields, "demo_tick", newSViv((IV)tfdemo_demo_tick(demo->state)));
	store(aTHX_ fields, "server_tick", newSViv((IV)tfdemo_server_tick(demo->state)));
	store(aTHX_ fields, "world_min", new_vector(aTHX_ &frame, min[0], min[1], min[2]));
	store(aTHX_ fields, "world_max", new_vector(aTHX_ &frame, max[0], max[1], max[2]));
	GAME_STATE_LIST(fields, "players", state, &frame, tfdemo_player_state, tfdemo_game_state_player_count,
		tfdemo_game_state_player, new_player_state);
	GAME_STATE_LIST(fields, "buildings", state, &frame, tfdemo_building_state, tfdemo_game_state_building_count,
		tfdemo_game_state_building, new_building_state);
	GAME_STATE_LIST(fields, "projectiles", state, &frame, tfdemo_projectile_state,
		tfdemo_game_state_projectile_count, tfdemo_game_state_projectile, new_projectile_state);
	GAME_STATE_LIST(fields, "control_points", state, &frame, tfdemo_control_point_state,
		tfdemo_game_state_control_point_count, tfdemo_game_state_control_point, new_control_point_state);
	GAME_STATE_LIST(fields, "carts", state, &frame, tfdemo_cart_state, tfdemo_game_state_cart_count,
		tfdemo_game_state_cart, new_cart_state);
	if (status != TFDEMO_OK) {
		SV *message = sv_2mortal(new_demo_cstring(aTHX_ tfdemo_last_error()));
		tfdemo_game_state_free(state);
		throw_status_message(aTHX_ status, message);
	}
	tfdemo_game_state_free(state);
	if (frame.error) croak_sv(sv_2mortal(frame.error));
	return newRV_inc((SV *)fields);
}

static SV *new_player_scores(pTHX_ const tfdemo_player_scores *scores) {
	HV *fields = newHV();
	STORE_IV(fields, scores, points);
	STORE_IV(fields, scores, kills);
	STORE_IV(fields, scores, deaths);
	STORE_IV(fields, scores, damage);
	STORE_IV(fields, scores, damage_assist);
	STORE_IV(fields, scores, healing);
	STORE_IV(fields, scores, healing_assist);
	STORE_IV(fields, scores, bonus_points);
	STORE_IV(fields, scores, damage_blocked);
	STORE_IV(fields, scores, support);
	return hash_ref(aTHX_ fields);
}

static SV *new_score_data(pTHX_ const tfdemo_score_data *scores) {
	HV *fields = newHV();
	STORE_IV(fields, scores, captures);
	STORE_IV(fields, scores, defenses);
	STORE_IV(fields, scores, kills);
	STORE_IV(fields, scores, deaths);
	STORE_IV(fields, scores, suicides);
	STORE_IV(fields, scores, dominations);
	STORE_IV(fields, scores, revenges);
	STORE_IV(fields, scores, buildings_built);
	STORE_IV(fields, scores, buildings_destroyed);
	STORE_IV(fields, scores, headshots);
	STORE_IV(fields, scores, backstabs);
	STORE_IV(fields, scores, healing);
	STORE_IV(fields, scores, ubercharges);
	STORE_IV(fields, scores, teleports);
	STORE_IV(fields, scores, damage);
	STORE_IV(fields, scores, crits);
	STORE_IV(fields, scores, resupplies);
	STORE_IV(fields, scores, assists);
	STORE_IV(fields, scores, bonus_points);
	STORE_IV(fields, scores, points);
	return hash_ref(aTHX_ fields);
}

static SV *new_summary_user(pTHX_ const tfdemo_summary_user_info *user, const int32_t spawns[10]) {
	HV *fields = newHV();
	AV *classes = newAV();
	int i;

	for (i = 0; i < 10; ++i) av_push(classes, newSViv((IV)spawns[i]));
	STORE_IV(fields, user, user_id);
	STORE_IV(fields, user, entity_index);
	STORE_STRING(fields, user, name);
	STORE_STRING(fields, user, steam_id);
	STORE_BOOL(fields, user, is_bot);
	STORE_IV(fields, user, team);
	store(aTHX_ fields, "spawns", newRV_noinc((SV *)classes));
	store(aTHX_ fields, "scores", new_player_scores(aTHX_ &user->scores));
	store(aTHX_ fields, "match_scores", new_score_data(aTHX_ &user->match_scores));
	store(aTHX_ fields, "round_scores", new_score_data(aTHX_ &user->round_scores));
	STORE_BOOL(fields, user, scoreboard_sent);
	return hash_ref(aTHX_ fields);
}

static SV *new_chat_line(pTHX_ const tfdemo_chat *chat, int32_t tick) {
	HV *fields = newHV();
	store(aTHX_ fields, "tick", newSViv((IV)tick));
	STORE_STRING(fields, chat, kind);
	STORE_IV(fields, chat, client);
	store(aTHX_ fields, "from", new_demo_cstring(aTHX_ chat->sender));
	STORE_STRING(fields, chat, text);
	return hash_ref(aTHX_ fields);
}

static SV *new_death(pTHX_ const tfdemo_death_info *death) {
	HV *fields = newHV();
	STORE_IV(fields, death, tick);
	STORE_IV(fields, death, victim);
	STORE_IV(fields, death, attacker);
	STORE_BOOL(fields, death, has_assister);
	STORE_IV(fields, death, assister);
	STORE_STRING(fields, death, weapon);
	STORE_IV(fields, death, custom_kill);
	STORE_IV(fields, death, death_flags);
	STORE_BOOL(fields, death, feign_death);
	return hash_ref(aTHX_ fields);
}

static SV *new_round(pTHX_ const tfdemo_round_info *round) {
	HV *fields = newHV();
	STORE_IV(fields, round, end_tick);
	STORE_IV(fields, round, winner);
	STORE_IV(fields, round, win_reason);
	STORE_NV(fields, round, length);
	return hash_ref(aTHX_ fields);
}

static SV *new_pause(pTHX_ const tfdemo_pause_info *pause) {
	HV *fields = newHV();
	STORE_IV(fields, pause, from);
	STORE_IV(fields, pause, to);
	return hash_ref(aTHX_ fields);
}

static SV *new_direct_hit(pTHX_ const tfdemo_direct_hit_info *hit) {
	HV *fields = newHV();
	STORE_IV(fields, hit, tick);
	STORE_IV(fields, hit, victim);
	STORE_IV(fields, hit, attacker);
	STORE_IV(fields, hit, victim_user_id);
	STORE_IV(fields, hit, attacker_user_id);
	STORE_IV(fields, hit, kind);
	STORE_BOOL(fields, hit, critical);
	STORE_IV(fields, hit, damage);
	return hash_ref(aTHX_ fields);
}

/* Appends a hash per element of a summary list; throws when a getter fails. */
#define SUMMARY_LIST(fields, name, parser, kind, count_of, get, make) \
	do { \
		AV *list = newAV(); \
		size_t index; \
		store(aTHX_ (fields), (name), newRV_noinc((SV *)list)); \
		for (index = 0; index < count_of(parser); ++index) { \
			kind element; \
			const tfdemo_status status = get((parser), index, &element); \
			if (status != TFDEMO_OK) throw_status(aTHX_ status); \
			av_push(list, make(aTHX_ &element)); \
		} \
	} while (0)

/* The match summary so far, as a hash reference of plain values. */
static SV *new_summary(pTHX_ demo_parser *demo) {
	const tfdemo_parser *parser = demo->state;
	HV *fields = (HV *)sv_2mortal((SV *)newHV());
	AV *users = newAV();
	AV *chat = newAV();
	size_t index;

	store(aTHX_ fields, "users", newRV_noinc((SV *)users));
	for (index = 0; index < tfdemo_summary_user_count(parser); ++index) {
		tfdemo_summary_user_info user;
		int32_t spawns[10];
		tfdemo_status status = tfdemo_summary_user(parser, index, &user);
		if (status == TFDEMO_OK) status = tfdemo_summary_user_spawns(parser, index, spawns);
		if (status != TFDEMO_OK) throw_status(aTHX_ status);
		av_push(users, new_summary_user(aTHX_ &user, spawns));
	}
	store(aTHX_ fields, "chat", newRV_noinc((SV *)chat));
	for (index = 0; index < tfdemo_summary_chat_count(parser); ++index) {
		tfdemo_chat line;
		int32_t tick = 0;
		const tfdemo_status status = tfdemo_summary_chat(parser, index, &line, &tick);
		if (status != TFDEMO_OK) throw_status(aTHX_ status);
		av_push(chat, new_chat_line(aTHX_ &line, tick));
	}
	SUMMARY_LIST(fields, "deaths", parser, tfdemo_death_info, tfdemo_summary_death_count, tfdemo_summary_death, new_death);
	SUMMARY_LIST(fields, "rounds", parser, tfdemo_round_info, tfdemo_summary_round_count, tfdemo_summary_round, new_round);
	SUMMARY_LIST(fields, "pauses", parser, tfdemo_pause_info, tfdemo_summary_pause_count, tfdemo_summary_pause, new_pause);
	SUMMARY_LIST(fields, "direct_hits", parser, tfdemo_direct_hit_info, tfdemo_direct_hit_count, tfdemo_direct_hit, new_direct_hit);
	store(aTHX_ fields, "start_tick", newSViv((IV)tfdemo_summary_start_tick(parser)));
	store(aTHX_ fields, "tick_interval", newSVnv((NV)tfdemo_tick_interval(parser)));
	return newRV_inc((SV *)fields);
}

/* A copy of a string table: its name and each entry's text and user data. */
static SV *new_string_table(pTHX_ const tfdemo_parser *parser, int32_t table_id) {
	HV *fields = newHV();
	AV *texts = newAV();
	AV *user_data = newAV();
	const int32_t size = tfdemo_string_table_size(parser, table_id);
	int32_t index;

	for (index = 0; index < size; ++index) {
		size_t length = 0;
		const uint8_t *data = tfdemo_string_table_user_data(parser, table_id, index, &length);
		av_push(texts, new_demo_cstring(aTHX_ tfdemo_string_table_text(parser, table_id, index)));
		av_push(user_data, data ? newSVpvn((const char *)data, length) : newSV(0));
	}
	store(aTHX_ fields, "name", new_demo_cstring(aTHX_ tfdemo_string_table_name(parser, table_id)));
	store(aTHX_ fields, "texts", newRV_noinc((SV *)texts));
	store(aTHX_ fields, "user_data", newRV_noinc((SV *)user_data));
	return hash_ref(aTHX_ fields);
}

static SV *new_server_info(pTHX_ const tfdemo_server_info *info) {
	HV *fields = newHV();
	const char os[2] = {info->os, 0};
	STORE_IV(fields, info, protocol);
	STORE_BOOL(fields, info, is_hltv);
	STORE_BOOL(fields, info, is_dedicated);
	STORE_IV(fields, info, max_classes);
	STORE_IV(fields, info, player_slot);
	STORE_IV(fields, info, max_clients);
	STORE_NV(fields, info, tick_interval);
	store(aTHX_ fields, "os", newSVpv(os, 0));
	STORE_STRING(fields, info, game_dir);
	STORE_STRING(fields, info, map_name);
	STORE_STRING(fields, info, sky_name);
	STORE_STRING(fields, info, host_name);
	STORE_BOOL(fields, info, is_replay);
	return hash_ref(aTHX_ fields);
}

static SV *new_diagnostics(pTHX_ const tfdemo_diagnostics *diagnostics) {
	HV *fields = newHV();
	STORE_IV(fields, diagnostics, older_frame_deltas);
	STORE_IV(fields, diagnostics, unknown_snapshot_tables);
	STORE_IV(fields, diagnostics, undecodable_user_messages);
	STORE_IV(fields, diagnostics, dropped_sound_messages);
	return hash_ref(aTHX_ fields);
}

/* ------------------------------------------------------------- connections */

/* The names of tfnet.h's enums as Games::TF2::Server takes and gives them,
 * each at its enum's value. */
static const char *const PHASE_NAMES[] = {"signon", "in_game", "disconnected"};
static const char *const CAUSE_NAMES[] = {"server", "timeout", "error", "local"};
static const char *const CVAR_STATUS_NAMES[] = {"value", "not_found", "not_valid", "protected", "unanswered"};
static const char *const SOURCE_NAMES[] = {"user_messages", "chat", "menus", "convars", "prints", "cvar_queries"};
static const char *const EVENT_TYPE_NAMES[] = {"ServerInfo", "InGame", "LevelChange", "Disconnected", "EntityFrame",
	"GameEvent", "UserMessage", "Chat", "Menu", "Convars", "Print", "Stats", "CvarQuery"};

#define NAME_COUNT(names) (sizeof(names) / sizeof((names)[0]))
#define NAME_OF(names, value) ((size_t)(value) < NAME_COUNT(names) ? (names)[(size_t)(value)] : "")

/* The value of a name in `names`; throws Argument for an unknown one. */
static int value_of_name(pTHX_ const char *const *names, size_t count, const char *what, SV *name) {
	const char *text = SvOK(name) ? SvPV_nolen(name) : "";
	size_t i;

	for (i = 0; i < count; ++i) {
		if (strEQ(names[i], text)) return (int)i;
	}
	throw_status_message(aTHX_ TFDEMO_ERROR_ARGUMENT, sv_2mortal(newSVpvf("Games::TF2::Server: no %s %s", what, text)));
	return -1;
}

static void check(pTHX_ tfdemo_status status) {
	if (status != TFDEMO_OK) throw_status(aTHX_ status);
}

static SV *new_uint64(pTHX_ uint64_t value) {
#if UVSIZE >= 8
	return newSVuv((UV)value);
#else
	if (value <= UV_MAX) return newSVuv((UV)value);
	return newSVnv((NV)value);
#endif
}

static tfnet_connection *connection_of(pTHX_ SV *self) {
	demo_parser *demo = demo_of(aTHX_ self);
	if (!demo->connection) croak("Games::TF2::Server: not a " CONNECTION_CLASS);
	return demo->connection;
}

/* Text a connection sends: the UTF-8 bytes of a Perl string. */
static const char *sent_text(pTHX_ SV *text) {
	return SvOK(text) ? SvPVutf8_nolen(text) : "";
}

/* Applies the connection options of a hash; a failure is kept in `status`. */
static tfdemo_status apply_options(pTHX_ tfnet_options *options, HV *fields) {
	SV **value;
	tfdemo_status status = TFDEMO_OK;

	if ((value = hv_fetchs(fields, "tables", 0)) && SvOK(*value)) status = tfnet_options_set_tables(options, SvPV_nolen(*value));
	if (status == TFDEMO_OK && (value = hv_fetchs(fields, "name", 0)) && SvOK(*value))
		status = tfnet_options_set_name(options, sent_text(aTHX_ *value));
	if (status == TFDEMO_OK && (value = hv_fetchs(fields, "version", 0)) && SvOK(*value))
		status = tfnet_options_set_version(options, sent_text(aTHX_ *value));
	if (status == TFDEMO_OK && (value = hv_fetchs(fields, "password", 0)) && SvOK(*value))
		status = tfnet_options_set_password(options, sent_text(aTHX_ *value));
	if (status == TFDEMO_OK && (value = hv_fetchs(fields, "steam_id", 0)) && SvOK(*value))
		status = tfnet_options_set_steam_id(options, (uint64_t)strtoull(SvPV_nolen(*value), NULL, 10));
	if (status == TFDEMO_OK && (value = hv_fetchs(fields, "user_info", 0)) && SvROK(*value)) {
		HV *user_info = (HV *)SvRV(*value);
		HE *entry;
		hv_iterinit(user_info);
		while (status == TFDEMO_OK && (entry = hv_iternext(user_info))) {
			status = tfnet_options_set_user_info(
				options, sent_text(aTHX_ hv_iterkeysv(entry)), sent_text(aTHX_ hv_iterval(user_info, entry)));
		}
	}
	if (status == TFDEMO_OK && (value = hv_fetchs(fields, "cvar_answers", 0)) && SvROK(*value)) {
		HV *answers = (HV *)SvRV(*value);
		HE *entry;
		hv_iterinit(answers);
		while (status == TFDEMO_OK && (entry = hv_iternext(answers))) {
			AV *answer = (AV *)SvRV(hv_iterval(answers, entry));
			SV **answer_status = av_fetch(answer, 0, 0);
			SV **answer_value = av_fetch(answer, 1, 0);
			const int cvar_status = value_of_name(
				aTHX_ CVAR_STATUS_NAMES, NAME_COUNT(CVAR_STATUS_NAMES), "cvar status", answer_status ? *answer_status : &PL_sv_undef);
			status = tfnet_options_set_cvar_answer(options, sent_text(aTHX_ hv_iterkeysv(entry)), (tfnet_cvar_status)cvar_status,
				answer_value && SvOK(*answer_value) ? sent_text(aTHX_ *answer_value) : NULL);
		}
	}
	if (status == TFDEMO_OK) {
		SV **connect_ms = hv_fetchs(fields, "connect_timeout", 0);
		SV **silence_ms = hv_fetchs(fields, "silence_timeout", 0);
		if (connect_ms && silence_ms) status = tfnet_options_set_timeouts(options, (int32_t)SvIV(*connect_ms), (int32_t)SvIV(*silence_ms));
	}
	if (status == TFDEMO_OK) {
		SV **entities = hv_fetchs(fields, "entities", 0);
		SV **temp_entities = hv_fetchs(fields, "temp_entities", 0);
		SV **sounds = hv_fetchs(fields, "sounds", 0);
		tfdemo_options parse = tfdemo_default_options();
		if (entities) parse.entities = SvTRUE(*entities) ? 1 : 0;
		if (temp_entities) parse.temp_entities = SvTRUE(*temp_entities) ? 1 : 0;
		if (sounds) parse.sounds = SvTRUE(*sounds) ? 1 : 0;
		status = tfnet_options_set_parse(options, &parse);
	}
	return status;
}

/* Whether a subscribed property name ("name" or "table.name") names the
 * flat property `prop` of a class. */
static int names_prop(const tfdemo_parser *state, int32_t class_id, int32_t prop, const char *subscribed) {
	const char *table = tfdemo_class_prop_table(state, class_id, prop);
	const char *name = tfdemo_class_prop_name(state, class_id, prop);
	size_t table_length;

	if (!name) return 0;
	if (strEQ(subscribed, name)) return 1;
	if (!table) return 0;
	table_length = strlen(table);
	return strnEQ(subscribed, table, table_length) && subscribed[table_length] == '.' && strEQ(subscribed + table_length + 1, name);
}

/*
 * The elements of an array property of an entity frame, which tfnet.h
 * does not hand out: read from the entity of the connection's state, the
 * one property its class has under that name. undef when the entity is
 * gone or the name is not one property's.
 */
static SV *new_frame_array(pTHX_ frame_context *frame, int32_t index, const char *subscribed) {
	const tfdemo_parser *state = frame->demo->state;
	const tfdemo_entity *entity = tfdemo_get_entity(state, index);
	int32_t class_id;
	int32_t count;
	int32_t prop;
	int32_t found = -1;
	tfdemo_prop_value value;
	tfdemo_status status;

	if (!entity || !subscribed) return newSV(0);
	class_id = tfdemo_entity_class(entity);
	count = tfdemo_class_prop_count(state, class_id);
	for (prop = 0; prop < count; ++prop) {
		if (!names_prop(state, class_id, prop, subscribed)) continue;
		if (found >= 0) return newSV(0);
		found = prop;
	}
	if (found < 0) return newSV(0);
	status = tfdemo_entity_prop(entity, found, &value);
	if (status != TFDEMO_OK) {
		keep_status(aTHX_ frame, status);
		return newSV(0);
	}
	if (value.type != TFDEMO_PROP_ARRAY) return newSV(0);
	return new_prop_value(aTHX_ frame, entity, read_entity_element, found, &value);
}

static SV *new_frame_entity(pTHX_ frame_context *frame, size_t event, size_t entity_number) {
	const tfnet_connection *connection = frame->demo->connection;
	tfnet_frame_entity entity;
	HV *fields;
	HV *props;
	size_t prop;
	tfdemo_status status = tfnet_frame_entity_at(connection, event, entity_number, &entity);

	if (status != TFDEMO_OK) {
		keep_status(aTHX_ frame, status);
		return newSV(0);
	}
	fields = newHV();
	props = newHV();
	STORE_IV(fields, &entity, index);
	STORE_BOOL(fields, &entity, present);
	STORE_STRING(fields, &entity, class_name);
	STORE_IV(fields, &entity, serial);
	store(aTHX_ fields, "simulation_tick", entity.has_simulation_tick ? newSViv((IV)entity.simulation_tick) : newSV(0));
	for (prop = 0; prop < entity.prop_count && !frame->error; ++prop) {
		const char *name = NULL;
		tfdemo_prop_value value;
		SV *key;
		status = tfnet_frame_entity_prop(connection, event, entity_number, prop, &name, &value);
		if (status != TFDEMO_OK) {
			keep_status(aTHX_ frame, status);
			break;
		}
		if (value.type == TFDEMO_PROP_UNSET) continue;
		key = new_demo_cstring(aTHX_ name);
		(void)hv_store_ent(props, key,
			value.type == TFDEMO_PROP_ARRAY ? new_frame_array(aTHX_ frame, entity.index, name) : new_scalar_value(aTHX_ frame, &value), 0);
		SvREFCNT_dec(key);
	}
	store(aTHX_ fields, "props", newRV_noinc((SV *)props));
	return hash_ref(aTHX_ fields);
}

static SV *new_net_game_event_values(pTHX_ frame_context *frame, size_t event) {
	const tfnet_connection *connection = frame->demo->connection;
	const size_t count = tfnet_game_event_key_count(connection, event);
	HV *values = newHV();
	HV *seen = newHV();
	size_t key;

	for (key = 0; key < count; ++key) {
		const char *name = NULL;
		tfnet_value value;
		SV *key_sv;
		SV *value_sv;
		const tfdemo_status status = tfnet_game_event_key(connection, event, key, &name, &value);
		if (status != TFDEMO_OK) {
			keep_status(aTHX_ frame, status);
			break;
		}
		switch (value.type) {
		case TFNET_VALUE_STRING: value_sv = new_demo_cstring(aTHX_ value.string_value); break;
		case TFNET_VALUE_FLOAT: value_sv = newSVnv((NV)value.float_value); break;
		default: value_sv = newSViv((IV)value.int_value); break;
		}
		key_sv = new_unique_key(aTHX_ seen, name ? name : "", name ? strlen(name) : 0);
		(void)hv_store_ent(values, key_sv, value_sv, 0);
		SvREFCNT_dec(key_sv);
	}
	SvREFCNT_dec((SV *)seen);
	return newRV_noinc((SV *)values);
}

static SV *new_stats(pTHX_ const tfnet_stats *stats) {
	HV *fields = newHV();
	store(aTHX_ fields, "packets_received", new_uint64(aTHX_ stats->packets_received));
	store(aTHX_ fields, "bytes_received", new_uint64(aTHX_ stats->bytes_received));
	store(aTHX_ fields, "packets_sent", new_uint64(aTHX_ stats->packets_sent));
	store(aTHX_ fields, "bytes_sent", new_uint64(aTHX_ stats->bytes_sent));
	store(aTHX_ fields, "packets_lost", new_uint64(aTHX_ stats->packets_lost));
	store(aTHX_ fields, "packets_dropped", new_uint64(aTHX_ stats->packets_dropped));
	store(aTHX_ fields, "reliable_transfers", new_uint64(aTHX_ stats->reliable_transfers));
	store(aTHX_ fields, "entity_frames", new_uint64(aTHX_ stats->entity_frames));
	store(aTHX_ fields, "level_changes", new_uint64(aTHX_ stats->level_changes));
	store(aTHX_ fields, "connected_milliseconds", new_int64(aTHX_ stats->connected_milliseconds));
	return hash_ref(aTHX_ fields);
}

/* Stores the fields of an event of the last poll by its type; a failure
 * of the library is kept as the frame's exception. */
static void store_event_fields(pTHX_ frame_context *frame, HV *fields, size_t event, int32_t type) {
	const tfnet_connection *connection = frame->demo->connection;
	tfdemo_status status = TFDEMO_OK;

	switch (type) {
	case TFNET_EVENT_SERVER_INFO: {
		const tfdemo_server_info info = tfdemo_get_server_info(frame->demo->state);
		store(aTHX_ fields, "server_info", info.present ? new_server_info(aTHX_ &info) : newSV(0));
		break;
	}
	case TFNET_EVENT_DISCONNECTED: {
		tfnet_disconnect_cause cause = TFNET_CAUSE_ERROR;
		const char *reason = NULL;
		status = tfnet_event_disconnected(connection, event, &cause, &reason);
		store(aTHX_ fields, "cause", newSVpv(NAME_OF(CAUSE_NAMES, cause), 0));
		store(aTHX_ fields, "reason", new_demo_cstring(aTHX_ reason ? reason : ""));
		break;
	}
	case TFNET_EVENT_ENTITY_FRAME: {
		const size_t count = tfnet_frame_entity_count(connection, event);
		AV *entities = newAV();
		size_t entity;
		for (entity = 0; entity < count && !frame->error; ++entity) av_push(entities, new_frame_entity(aTHX_ frame, event, entity));
		store(aTHX_ fields, "entities", newRV_noinc((SV *)entities));
		break;
	}
	case TFNET_EVENT_GAME_EVENT:
		store(aTHX_ fields, "name", new_demo_cstring(aTHX_ tfnet_game_event_name(connection, event)));
		store(aTHX_ fields, "values", new_net_game_event_values(aTHX_ frame, event));
		break;
	case TFNET_EVENT_USER_MESSAGE: {
		const tfdemo_user_message *message = tfnet_user_message(connection, event);
		size_t bytes = 0;
		size_t bits = 0;
		const uint8_t *data = message ? tfdemo_user_message_data(message, &bytes, &bits) : NULL;
		if (!message) break;
		store(aTHX_ fields, "type", newSViv((IV)tfdemo_user_message_type(message)));
		store(aTHX_ fields, "name", new_demo_cstring(aTHX_ tfdemo_user_message_name(message)));
		store(aTHX_ fields, "data", data ? newSVpvn((const char *)data, bytes) : newSVpvs(""));
		store(aTHX_ fields, "bits", newSVuv((UV)bits));
		store(aTHX_ fields, "chat", new_chat(aTHX_ frame, message));
		break;
	}
	case TFNET_EVENT_CHAT: {
		tfdemo_chat chat;
		status = tfnet_chat(connection, event, &chat);
		if (status != TFDEMO_OK) break;
		STORE_STRING(fields, &chat, kind);
		STORE_IV(fields, &chat, client);
		store(aTHX_ fields, "from", new_demo_cstring(aTHX_ chat.sender));
		STORE_STRING(fields, &chat, text);
		break;
	}
	case TFNET_EVENT_MENU: {
		tfnet_menu menu;
		AV *items = newAV();
		const size_t count = tfnet_menu_item_count(connection, event);
		size_t item;
		store(aTHX_ fields, "items", newRV_noinc((SV *)items));
		status = tfnet_menu_of(connection, event, &menu);
		if (status != TFDEMO_OK) break;
		STORE_STRING(fields, &menu, text);
		STORE_UV(fields, &menu, keys);
		STORE_IV(fields, &menu, display_seconds);
		for (item = 0; item < count && status == TFDEMO_OK; ++item) {
			tfnet_menu_item menu_item;
			HV *item_fields;
			status = tfnet_menu_item_at(connection, event, item, &menu_item);
			if (status != TFDEMO_OK) break;
			item_fields = newHV();
			STORE_IV(item_fields, &menu_item, key);
			STORE_STRING(item_fields, &menu_item, text);
			STORE_BOOL(item_fields, &menu_item, selectable);
			av_push(items, hash_ref(aTHX_ item_fields));
		}
		break;
	}
	case TFNET_EVENT_CONVARS: {
		HV *convars = newHV();
		const size_t count = tfnet_convar_count(connection, event);
		size_t convar;
		store(aTHX_ fields, "convars", newRV_noinc((SV *)convars));
		for (convar = 0; convar < count && status == TFDEMO_OK; ++convar) {
			const char *name = NULL;
			const char *value = NULL;
			SV *key;
			status = tfnet_convar(connection, event, convar, &name, &value);
			if (status != TFDEMO_OK) break;
			key = new_demo_cstring(aTHX_ name);
			(void)hv_store_ent(convars, key, new_demo_cstring(aTHX_ value), 0);
			SvREFCNT_dec(key);
		}
		break;
	}
	case TFNET_EVENT_PRINT: store(aTHX_ fields, "text", new_demo_cstring(aTHX_ tfnet_print_text(connection, event))); break;
	case TFNET_EVENT_STATS: {
		tfnet_stats stats;
		status = tfnet_event_stats(connection, event, &stats);
		if (status == TFDEMO_OK) store(aTHX_ fields, "stats", new_stats(aTHX_ &stats));
		break;
	}
	case TFNET_EVENT_CVAR_QUERY: {
		tfnet_cvar_query query;
		status = tfnet_cvar_query_of(connection, event, &query);
		if (status != TFDEMO_OK) break;
		STORE_STRING(fields, &query, name);
		STORE_IV(fields, &query, cookie);
		store(aTHX_ fields, "status", newSVpv(NAME_OF(CVAR_STATUS_NAMES, query.status), 0));
		STORE_STRING(fields, &query, value);
		break;
	}
	default: break;
	}
	if (status != TFDEMO_OK) keep_status(aTHX_ frame, status);
}

/* An event of the last poll as a hash: its type (the name of its class),
 * its tick and its fields. */
static SV *new_event(pTHX_ frame_context *frame, size_t event) {
	const int32_t type = tfnet_event_type_of(frame->demo->connection, event);
	HV *fields = newHV();

	store(aTHX_ fields, "type", newSVpv(NAME_OF(EVENT_TYPE_NAMES, type), 0));
	store(aTHX_ fields, "tick", newSViv((IV)tfnet_event_tick(frame->demo->connection, event)));
	store_event_fields(aTHX_ frame, fields, event, type);
	return hash_ref(aTHX_ fields);
}

MODULE = Games::TF2::Demo		PACKAGE = Games::TF2::Demo::_Parser

PROTOTYPES: DISABLE

SV *
default_options(class_name)
		const char *class_name
	PREINIT:
		tfdemo_options options;
		HV *defaults;
	CODE:
		PERL_UNUSED_VAR(class_name);
		options = tfdemo_default_options();
		defaults = newHV();
		store(aTHX_ defaults, "entities", newSViv(options.entities));
		store(aTHX_ defaults, "temp_entities", newSViv(options.temp_entities));
		store(aTHX_ defaults, "sounds", newSViv(options.sounds));
		store(aTHX_ defaults, "summary", newSViv(options.summary));
		RETVAL = newRV_noinc((SV *)defaults);
	OUTPUT:
		RETVAL

SV *
open_file(class_name, path, entities, temp_entities, sounds, summary)
		const char *class_name
		const char *path
		int entities
		int temp_entities
		int sounds
		int summary
	PREINIT:
		tfdemo_options options;
		tfdemo_parser *parser = NULL;
		tfdemo_status status;
	CODE:
		options = options_of(entities, temp_entities, sounds, summary);
		status = tfdemo_open_file(path, &options, &parser);
		if (status != TFDEMO_OK) throw_status(aTHX_ status);
		RETVAL = new_handle(aTHX_ class_name, parser, NULL);
	OUTPUT:
		RETVAL

SV *
open_memory(class_name, data, entities, temp_entities, sounds, summary)
		const char *class_name
		SV *data
		int entities
		int temp_entities
		int sounds
		int summary
	PREINIT:
		tfdemo_options options;
		tfdemo_parser *parser = NULL;
		tfdemo_status status;
		STRLEN size;
		const char *bytes;
	CODE:
		bytes = SvPVbyte(data, size);
		options = options_of(entities, temp_entities, sounds, summary);
		status = tfdemo_open_memory(bytes, size, &options, &parser);
		if (status != TFDEMO_OK) throw_status(aTHX_ status);
		RETVAL = new_handle(aTHX_ class_name, parser, NULL);
	OUTPUT:
		RETVAL

SV *
header(self)
		SV *self
	PREINIT:
		demo_parser *demo;
		tfdemo_header header;
		HV *fields;
	CODE:
		demo = demo_of(aTHX_ self);
		header = tfdemo_get_header(demo->state);
		fields = newHV();
		store(aTHX_ fields, "stamp", new_demo_cstring(aTHX_ header.stamp));
		store(aTHX_ fields, "demo_protocol", newSViv((IV)header.demo_protocol));
		store(aTHX_ fields, "network_protocol", newSViv((IV)header.network_protocol));
		store(aTHX_ fields, "server_name", new_demo_cstring(aTHX_ header.server_name));
		store(aTHX_ fields, "client_name", new_demo_cstring(aTHX_ header.client_name));
		store(aTHX_ fields, "map_name", new_demo_cstring(aTHX_ header.map_name));
		store(aTHX_ fields, "game_directory", new_demo_cstring(aTHX_ header.game_directory));
		store(aTHX_ fields, "playback_time", newSVnv((NV)header.playback_time));
		store(aTHX_ fields, "playback_ticks", newSViv((IV)header.playback_ticks));
		store(aTHX_ fields, "playback_frames", newSViv((IV)header.playback_frames));
		store(aTHX_ fields, "signon_length", newSViv((IV)header.signon_length));
		RETVAL = newRV_noinc((SV *)fields);
	OUTPUT:
		RETVAL

void
callback_methods(class_name)
		const char *class_name
	PREINIT:
		size_t i;
	PPCODE:
		PERL_UNUSED_VAR(class_name);
		EXTEND(SP, (SSize_t)CALLBACK_COUNT);
		for (i = 0; i < CALLBACK_COUNT; ++i) mPUSHs(newSVpv(CALLBACK_METHODS[i], 0));

int
step(self, handler, mask)
		SV *self
		SV *handler
		UV mask
	CODE:
		RETVAL = handle_frames(aTHX_ demo_of(aTHX_ self), handler, (unsigned)mask, 0);
	OUTPUT:
		RETVAL

void
run(self, handler, mask)
		SV *self
		SV *handler
		UV mask
	CODE:
		(void)handle_frames(aTHX_ demo_of(aTHX_ self), handler, (unsigned)mask, 1);

SV *
last_frame_type(self)
		SV *self
	PREINIT:
		const char *name;
	CODE:
		name = tfdemo_frame_type_name(tfdemo_last_frame_type(demo_of(aTHX_ self)->state));
		RETVAL = name ? newSVpv(name, 0) : newSV(0);
	OUTPUT:
		RETVAL

int
last_frame_tick(self)
		SV *self
	CODE:
		RETVAL = (int)tfdemo_last_frame_tick(demo_of(aTHX_ self)->state);
	OUTPUT:
		RETVAL

SV *
server_info(self)
		SV *self
	PREINIT:
		tfdemo_server_info info;
	CODE:
		info = tfdemo_get_server_info(demo_of(aTHX_ self)->state);
		RETVAL = info.present ? new_server_info(aTHX_ &info) : newSV(0);
	OUTPUT:
		RETVAL

SV *
diagnostics(self)
		SV *self
	PREINIT:
		tfdemo_diagnostics diagnostics;
	CODE:
		diagnostics = tfdemo_get_diagnostics(demo_of(aTHX_ self)->state);
		RETVAL = new_diagnostics(aTHX_ &diagnostics);
	OUTPUT:
		RETVAL

SV *
game_state(self)
		SV *self
	CODE:
		RETVAL = new_game_state(aTHX_ demo_of(aTHX_ self));
	OUTPUT:
		RETVAL

SV *
summary(self)
		SV *self
	CODE:
		RETVAL = new_summary(aTHX_ demo_of(aTHX_ self));
	OUTPUT:
		RETVAL

SV *
player_by_entity(self, index)
		SV *self
		int index
	PREINIT:
		tfdemo_player_info player;
		tfdemo_status status;
	CODE:
		status = tfdemo_player_by_entity(demo_of(aTHX_ self)->state, (int32_t)index, &player);
		RETVAL = player_or_undef(aTHX_ status, &player);
	OUTPUT:
		RETVAL

SV *
player_by_user_id(self, user_id)
		SV *self
		int user_id
	PREINIT:
		tfdemo_player_info player;
		tfdemo_status status;
	CODE:
		status = tfdemo_player_by_user_id(demo_of(aTHX_ self)->state, (int32_t)user_id, &player);
		RETVAL = player_or_undef(aTHX_ status, &player);
	OUTPUT:
		RETVAL

void
players(self)
		SV *self
	PREINIT:
		const tfdemo_parser *parser;
		int32_t table_id;
		int32_t size;
		int32_t index;
	PPCODE:
		parser = demo_of(aTHX_ self)->state;
		table_id = tfdemo_string_table_find(parser, "userinfo");
		size = table_id >= 0 ? tfdemo_string_table_size(parser, table_id) : 0;
		/* The userinfo entry of a player is at its entity index minus 1. */
		for (index = 1; index <= size; ++index) {
			tfdemo_player_info player;
			if (tfdemo_player_by_entity(parser, index, &player) != TFDEMO_OK) continue;
			mXPUSHs(new_player_info(aTHX_ &player));
		}

void
string_table_names(self)
		SV *self
	PREINIT:
		const tfdemo_parser *parser;
		int32_t table_id;
		int32_t count;
	PPCODE:
		parser = demo_of(aTHX_ self)->state;
		count = tfdemo_string_table_count(parser);
		EXTEND(SP, count);
		for (table_id = 0; table_id < count; ++table_id) mPUSHs(new_demo_cstring(aTHX_ tfdemo_string_table_name(parser, table_id)));

SV *
string_table(self, name)
		SV *self
		SV *name
	PREINIT:
		const tfdemo_parser *parser;
		int32_t table_id;
	CODE:
		parser = demo_of(aTHX_ self)->state;
		table_id = tfdemo_string_table_find(parser, SvPVutf8_nolen(name));
		RETVAL = table_id >= 0 ? new_string_table(aTHX_ parser, table_id) : newSV(0);
	OUTPUT:
		RETVAL

SV *
entity(self, index)
		SV *self
		int index
	PREINIT:
		demo_parser *demo;
		const tfdemo_entity *entity;
		frame_context frame;
		HV *fields;
	CODE:
		demo = demo_of(aTHX_ self);
		entity = tfdemo_get_entity(demo->state, (int32_t)index);
		if (!entity) XSRETURN_UNDEF;
		frame.demo = demo;
		frame.handler = NULL;
		frame.error = NULL;
		fields = (HV *)sv_2mortal((SV *)newHV());
		store(aTHX_ fields, "index", newSViv((IV)tfdemo_entity_index(entity)));
		store(aTHX_ fields, "serial", newSViv((IV)tfdemo_entity_serial(entity)));
		store(aTHX_ fields, "class_name", new_demo_cstring(aTHX_ tfdemo_class_name(demo->state, tfdemo_entity_class(entity))));
		store(aTHX_ fields, "in_pvs", newSViv(tfdemo_entity_in_pvs(entity) ? 1 : 0));
		store(aTHX_ fields, "props", new_all_props(aTHX_ &frame, entity));
		if (frame.error) croak_sv(sv_2mortal(frame.error));
		RETVAL = newRV_inc((SV *)fields);
	OUTPUT:
		RETVAL

int
CLONE_SKIP(...)
	CODE:
		PERL_UNUSED_VAR(items);
		RETVAL = 1;
	OUTPUT:
		RETVAL

void
DESTROY(self)
		SV *self
	PREINIT:
		demo_parser *demo;
	CODE:
		demo = demo_of(aTHX_ self);
		if (demo->connection) tfnet_free(demo->connection);
		if (demo->parser) tfdemo_free(demo->parser);
		SvREFCNT_dec((SV *)demo->class_keys);
		Safefree(demo);

MODULE = Games::TF2::Demo		PACKAGE = Games::TF2::Server::_Connection

PROTOTYPES: DISABLE

void
names(class_name, what)
		const char *class_name
		const char *what
	PREINIT:
		const char *const *names = NULL;
		size_t count = 0;
		size_t i;
	PPCODE:
		PERL_UNUSED_VAR(class_name);
		if (strEQ(what, "cvar_status")) {
			names = CVAR_STATUS_NAMES;
			count = NAME_COUNT(CVAR_STATUS_NAMES);
		} else if (strEQ(what, "source")) {
			names = SOURCE_NAMES;
			count = NAME_COUNT(SOURCE_NAMES);
		} else if (strEQ(what, "event_type")) {
			names = EVENT_TYPE_NAMES;
			count = NAME_COUNT(EVENT_TYPE_NAMES);
		} else {
			croak("Games::TF2::Server: no names of %s", what);
		}
		EXTEND(SP, (SSize_t)count);
		for (i = 0; i < count; ++i) mPUSHs(newSVpv(names[i], 0));

SV *
connect(class_name, is_player, address, fields)
		const char *class_name
		int is_player
		const char *address
		HV *fields
	PREINIT:
		tfnet_options *options;
		tfnet_connection *connection = NULL;
		tfdemo_status status;
	CODE:
		options = tfnet_options_new(is_player ? TFNET_PLAYER : TFNET_SPECTATOR, address);
		if (!options) throw_message(aTHX_ TFDEMO_ERROR_INTERNAL, "Games::TF2::Server: no memory for the options");
		ENTER;
		SAVEDESTRUCTOR(tfnet_options_free, options);
		status = apply_options(aTHX_ options, fields);
		if (status == TFDEMO_OK) status = tfnet_connect(options, &connection);
		check(aTHX_ status);
		LEAVE;
		RETVAL = new_handle(aTHX_ class_name, NULL, connection);
	OUTPUT:
		RETVAL

void
poll(self, timeout)
		SV *self
		int timeout
	PREINIT:
		demo_parser *demo;
		frame_context frame;
		size_t count = 0;
		size_t event;
	PPCODE:
		demo = demo_of(aTHX_ self);
		(void)connection_of(aTHX_ self);
		check(aTHX_ tfnet_poll(demo->connection, (int32_t)timeout, &count));
		frame.demo = demo;
		frame.handler = NULL;
		frame.error = NULL;
		/* Building an event can call Perl code (Games::TF2::Demo::Vector->new
		 * for vectors), which pushes from PL_stack_sp and may move the stack:
		 * SP is put back before and fetched again after every event. */
		for (event = 0; event < count && !frame.error; ++event) {
			SV *fields;
			PUTBACK;
			fields = new_event(aTHX_ &frame, event);
			SPAGAIN;
			mXPUSHs(fields);
		}
		if (frame.error) croak_sv(sv_2mortal(frame.error));

SV *
phase(self)
		SV *self
	CODE:
		RETVAL = newSVpv(NAME_OF(PHASE_NAMES, tfnet_get_phase(connection_of(aTHX_ self))), 0);
	OUTPUT:
		RETVAL

SV *
version(self)
		SV *self
	CODE:
		RETVAL = new_demo_cstring(aTHX_ tfnet_get_version(connection_of(aTHX_ self)));
	OUTPUT:
		RETVAL

SV *
stats(self)
		SV *self
	PREINIT:
		tfnet_stats stats;
	CODE:
		stats = tfnet_get_stats(connection_of(aTHX_ self));
		RETVAL = new_stats(aTHX_ &stats);
	OUTPUT:
		RETVAL

void
send_command(self, command)
		SV *self
		SV *command
	CODE:
		check(aTHX_ tfnet_send_command(connection_of(aTHX_ self), sent_text(aTHX_ command)));

void
set_controls(self, buttons, pitch, yaw, roll, has_movement, forward, side, up, impulse, weapon_select)
		SV *self
		UV buttons
		NV pitch
		NV yaw
		NV roll
		int has_movement
		NV forward
		NV side
		NV up
		UV impulse
		IV weapon_select
	PREINIT:
		tfnet_controls controls;
	CODE:
		Zero(&controls, 1, tfnet_controls);
		controls.buttons = (uint32_t)buttons;
		controls.view_angles[0] = (float)pitch;
		controls.view_angles[1] = (float)yaw;
		controls.view_angles[2] = (float)roll;
		controls.has_movement = has_movement ? 1 : 0;
		controls.movement[0] = (float)forward;
		controls.movement[1] = (float)side;
		controls.movement[2] = (float)up;
		controls.impulse = (uint8_t)impulse;
		controls.weapon_select = (int32_t)weapon_select;
		check(aTHX_ tfnet_set_controls(connection_of(aTHX_ self), &controls));

void
set_cvar_answer(self, name, status, value)
		SV *self
		SV *name
		SV *status
		SV *value
	PREINIT:
		int cvar_status;
	CODE:
		cvar_status = value_of_name(aTHX_ CVAR_STATUS_NAMES, NAME_COUNT(CVAR_STATUS_NAMES), "cvar status", status);
		check(aTHX_ tfnet_set_cvar_answer(connection_of(aTHX_ self), sent_text(aTHX_ name), (tfnet_cvar_status)cvar_status,
			SvOK(value) ? sent_text(aTHX_ value) : NULL));

void
silence(self, milliseconds)
		SV *self
		int milliseconds
	CODE:
		check(aTHX_ tfnet_silence(connection_of(aTHX_ self), (int32_t)milliseconds));

void
disconnect(self, reason)
		SV *self
		SV *reason
	CODE:
		check(aTHX_ tfnet_disconnect(connection_of(aTHX_ self), sent_text(aTHX_ reason)));

void
subscribe_entity_index(self, index, on)
		SV *self
		int index
		int on
	CODE:
		check(aTHX_ tfnet_subscribe_entity_index(connection_of(aTHX_ self), (int32_t)index, on ? 1 : 0));

void
subscribe_entity_class(self, class_name, on)
		SV *self
		SV *class_name
		int on
	CODE:
		check(aTHX_ tfnet_subscribe_entity_class(connection_of(aTHX_ self), sent_text(aTHX_ class_name), on ? 1 : 0));

void
subscribe_entity_self(self, on)
		SV *self
		int on
	CODE:
		check(aTHX_ tfnet_subscribe_entity_self(connection_of(aTHX_ self), on ? 1 : 0));

void
subscribe_prop(self, name, on)
		SV *self
		SV *name
		int on
	CODE:
		check(aTHX_ tfnet_subscribe_prop(connection_of(aTHX_ self), sent_text(aTHX_ name), on ? 1 : 0));

void
subscribe_events(self, on)
		SV *self
		int on
	CODE:
		check(aTHX_ tfnet_subscribe_events(connection_of(aTHX_ self), on ? 1 : 0));

void
subscribe_event(self, name, on)
		SV *self
		SV *name
		int on
	CODE:
		check(aTHX_ tfnet_subscribe_event(connection_of(aTHX_ self), sent_text(aTHX_ name), on ? 1 : 0));

void
subscribe_source(self, source, on)
		SV *self
		SV *source
		int on
	PREINIT:
		int value;
	CODE:
		value = value_of_name(aTHX_ SOURCE_NAMES, NAME_COUNT(SOURCE_NAMES), "source", source);
		check(aTHX_ tfnet_subscribe(connection_of(aTHX_ self), (tfnet_source)value, on ? 1 : 0));

void
subscribe_stats(self, milliseconds)
		SV *self
		int milliseconds
	CODE:
		check(aTHX_ tfnet_subscribe_stats(connection_of(aTHX_ self), (int32_t)milliseconds));

IV
simulation_tick(class_name, value, tick, entity_index)
		const char *class_name
		IV value
		int tick
		int entity_index
	CODE:
		PERL_UNUSED_VAR(class_name);
		RETVAL = (IV)tfnet_simulation_tick((int64_t)value, (int32_t)tick, (int32_t)entity_index);
	OUTPUT:
		RETVAL
