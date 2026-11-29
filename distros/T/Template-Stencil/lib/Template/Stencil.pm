package Template::Stencil;

use 5.010001;
use strict;
use warnings;

our $VERSION = '0.15';

require XSLoader;
XSLoader::load('Template::Stencil', $VERSION);

1;

__END__

=encoding utf8

=head1 NAME

Template::Stencil - a fast template engine

=head1 SYNOPSIS

    use Template::Stencil;

    my $stencil = Template::Stencil->new(
        template_dir => 'templates',
        wrapper      => 'wrapper.tmpl',
    );

    my $html = $stencil->render('index', {
        title => 'Hello',
        items => [ { name => 'one' }, { name => 'two' } ],
    });

    # index.tmpl
    # <h1>{% title | upper %}</h1>
    # <ul>
    # {% for item in items %}<li>{% item.name %}</li>
    # {% end %}
    # </ul>
    # {% switch status %}
    # {% case 200 %}ok
    # {% case [400 .. 499] %}client error
    # {% case /^5/ %}server error
    # {% default %}other
    # {% end %}

=head1 DESCRIPTION

Template::Stencil compiles a small C<{% %}> template grammar once into
packed bytecode held in a single memory arena, then renders it with a
threaded C interpreter that writes straight into an SV-backed buffer.
The returned scalar is that buffer.

Design points:

=over 4

=item * Compile once, render from cache forever. File templates are
cached with mtime revalidation; string templates are cached by content
hash in a bounded LRU.

=item * Zero per-render heap allocation and zero per-render system
calls at steady state (hash-key iteration is the one documented
exception - one small vector per hash loop).

=item * A C<switch>/C<case> block (a port of L<Switch::Declare>) whose
regular expressions are matched by an engine that cannot backtrack, so
no pattern - from a template or from the data - can stall a render.

=item * One engine per process/worker; nothing is shared, so nothing
is locked. Construct after fork (or just construct lazily - a
thread-cloned object rebuilds its own engine automatically).

=back

=head1 TEMPLATE SYNTAX

Everything uses one delimiter pair, C<{% %}>, and every block closes
with C<{% end %}>. Whitespace inside the delimiters is insignificant:
C<{%name%}> and C<{% name %}> are identical.

=head2 Output tags

    {% name %}              variable, HTML-escaped
    {% page.header %}       dotted path through hashrefs
    {% page.number[0] %}    array index; mixes freely: a.b[0][1].c
    {% raw name %}          same resolution, no escaping
    {% name | upper %}      filters (see below)

Auto-escaping replaces C<< < > & " ' >> with entities. C<raw> is the
opt-out. An undefined or missing path renders as the empty string
(croaks under C<strict>). Paths resolve innermost-scope-first: loop
variables and C<set> bindings shadow outer scopes; the data hashref
passed to C<render> is the outermost scope. Paths may be up to 8
segments deep; traversing through a blessed reference is an error.

=head2 Filters

    {% name | upper %}
    {% price | default('0.00') %}
    {% summary | trim | lower %}

Filters chain left to right. Auto-escaping happens once, after the
last filter, unless the tag is C<raw> or the chain ends in C<html>
(never double-escaped; a filter running after C<html> re-escapes,
because it changed the bytes). Built-ins, implemented in C:

    upper       uppercase (ASCII fast path, UTF-8 aware)
    lower       lowercase
    trim        strip leading/trailing whitespace
    html        HTML-escape now (marks the value escaped)
    uri         RFC 3986 percent-encoding of the component
    default(x)  replace undef or '' with the literal x
    fmt(f)      sprintf with exactly one conversion

C<fmt> is the number-formatting filter, in C:

    {% price | fmt('$%.2f') %}      $1.50
    {% id    | fmt('%08d')  %}      00000042
    {% hash  | fmt('%x')    %}      deadbeef

The format is one sprintf conversion - C<diouxXeEfgGs>, with the usual
flags, width and precision - surrounded by any literal text (C<%%> for
a literal percent). It is validated when the template compiles: a
second conversion, C<*>, a length modifier, C<%n>, or an oversized
width is a compile-time error, never a render-time surprise. Integer
conversions format the full IV/UV range on every platform; C<%s> with
a precision counts bytes, and never leaves a broken UTF-8 sequence
behind. Undef passes through, like the other filters.

User filters are Perl coderefs registered on the constructor:

    filters => { money => sub { sprintf '%.2f', $_[0] } }

    {% price | money %}
    {% s | repeat(3) %}     # coderef called as ->($value, 3)

A filter argument is a single string or number literal. Unknown filter
names are compile-time errors listing what is registered. A C<die>
inside a filter becomes a render error carrying the filter name and
template location. User filters cost a Perl call - the escape hatch,
not the fast path: an application through a coderef is ~100ns of
call-boundary before the body runs, where a built-in is free. If the
coderef is only C<sprintf>, use C<fmt>.

A registered filter can also decide a C<{% switch %}> arm, as a predicate:
C<{% case \&is_weekend %}> calls it with the topic and matches on a
true result (see L</Switch>).

=head2 Conditionals

    {% if expr %} ... {% elsif expr %} ... {% else %} ... {% end %}
    {% unless expr %} ... {% end %}

The expression grammar (no arithmetic or concatenation):

    operands     paths, numbers (42, 3.14, -2), strings ('a' or "a",
                 with \' \" \\ escapes), undef
    numeric      ==  !=  <  >  <=  >=
    string       eq  ne  lt  gt  le  ge
    boolean      && / and,  || / or,  ! / not,  ( ... )
    other        defined(path)

C<&&> and C<||> short-circuit and yield the deciding operand, exactly
like Perl. C<not> binds looser than comparisons, C<&&> tighter than
C<||>. Comparison operators are typed at compile time from their
spelling - C<==> compares numerically, C<eq> compares strings. A number
literal is exactly the number Perl gives the same digits, so
C<{% if v == 0.01 %}> is true for C<< v => 0.01 >>.

Truthiness follows Perl - C<undef>, C<0>, C<''> and C<'0'> are false -
with one deliberate extension: an unblessed B<empty> arrayref or
hashref is also false, so C<{% if items %}> guards a loop naturally.

=head2 Switch

    {% switch status %}
    {% case 200 %}            ok
    {% case "GET" %}          a string, compared with eq
    {% case /^\d+$/i %}       a regex (flags i m s x)
    {% case [400 .. 499] %}   an inclusive range
    {% case [1, 2, 3] %}      membership
    {% case == limit %}       numeric compare with a value in the data
    {% case eq page.name %}   string compare with a value in the data
    {% case =~ rules.slug %}  a pattern from the data (a qr// or a string)
    {% case \&is_weekend %}   a registered filter, as a predicate
    {% case ref(ARRAY) %}     a reference type; also ref, reftype(HASH),
                              isa(My::Class)
    {% case undef %}          the topic is undef or a missing path
    {% default %}             none of the above
    {% end %}

A port of L<Switch::Declare> into the template grammar, with its
semantics. The expression after C<switch> - any expression from the
grammar above - is the B<topic>. It is evaluated exactly once (a tied
value is FETCHed once, however many cases run), and each C<case> tests
it in turn: the first that matches runs its arm, and there is no
fallthrough. C<default>, if present, runs when nothing matched; with no
C<default>, a miss renders nothing. Only whitespace and C<{%# comments
%}> may come between C<{% switch %}> and the first arm, and they are not
rendered, so a switch can be laid out one arm per line.

The patterns:

=over 4

=item * B<A number> (C<200>, C<-5>, C<+5>, C<3.14>, C<.5>, C<1e3>)
compares with C<==>, and only against a topic that looks like a number
(Perl's C<looks_like_number>): C<"one"> never matches C<case 0>, and
C<" 42 "> matches C<case 42>. Integers compare exactly, so
C<9007199254740993> is not C<9007199254740992> even though a double
cannot tell them apart.

=item * B<A quoted string> compares with C<eq>, by character, whichever
way Perl happens to store the topic. It follows the expression grammar's
string rules: C<\'>, C<\"> and C<\\> are the only escapes.

=item * B<C</regex/flags>> matches with the engine described in
L</Regex> below.

=item * B<C<[LO .. HI]>> is an inclusive range. Each bound is typed by
its own spelling: C<[1 .. 9]> is numeric, C<["a" .. "m"]> compares
strings, and C<[1 .. "z"]> does one of each. A reversed range never
matches.

=item * B<C<[a, b, c]>> matches any member, each compared by its own
spelling, so a list can mix numbers and strings. A trailing comma is
fine; the commas are required.

=item * B<C<== path>> and B<C<eq path>> compare with a value in the
data - a data path, a loop variable, a C<set> binding, C<loop.index>.
C<==> needs both sides to look like numbers; C<eq> needs the value to be
defined; a missing value is a miss. The operand is always a path; for a
literal, write C<case 5>.

=item * B<C<=~ path>> matches against a pattern taken from the data: a
C<qr//> object, whose C<i m s x> flags are honoured (its charset
modifiers, C</n> and C</p> change nothing here, and C</xx> is refused),
or a plain string used as a pattern. It is compiled by the same engine
as a template's patterns, under the same limits, and kept in a small
per-engine cache. An undef value is a miss; another kind of reference,
or a pattern the engine refuses, is a render error naming the path.

=item * B<C<\&name>> calls the filter registered as C<name> (see
L</Filters>) with the topic, and matches if it returns a Perl-true value.
An unregistered name is a compile-time error, like an unknown filter,
and a built-in filter cannot be a predicate. A C<die> becomes a render
error carrying the predicate's name and the template location. Like any
user filter, it costs a Perl call.

=item * B<C<ref>> matches any reference; B<C<ref(TYPE)>> matches when
Perl's C<ref> of the topic is TYPE - C<ARRAY>, C<HASH>, C<CODE>,
C<Regexp>, ..., or exactly the class of an object. B<C<reftype(TYPE)>>
is the underlying type, seeing through blessing. B<C<isa(Class)>>
matches a blessed object derived from Class - an C<@ISA> walk that calls
no method, and never matches a class-name string or an unblessed
reference. TYPE and Class are barewords (C<My::Class>) or quoted strings.

=item * B<C<undef>> matches an undef topic or a missing path.

=back

B<Undef and types.> An undef topic matches only C<case undef>: never
C<0>, C<"">, C</^$/>, a range or a list, and a predicate is not even
called. Nothing in a switch warns. Under C<< strict => 1 >> a missing
topic or operand is not an error - a switch is a condition, like C<if> -
though printing an undef value inside an arm still is.

B<Scoping and keywords.> Each arm is a scope for C<set>, like an C<if>
branch. Arms can contain anything, other switches included, and a switch
counts toward the nesting limit. C<case> and C<default> are keywords only
directly inside a switch; anywhere else they are ordinary names, so a
data key called C<default> still prints with C<{% default %}> (inside an
arm, write C<{% raw default %}>). A C<case> or C<default> inside another
block within a switch is a compile-time error naming that block, as are
C<else> and C<elsif> directly inside a switch (write C<default>).

B<Cost.> A switch allocates nothing per render. A run of six or more
consecutive string cases is compiled into a sorted table and found by
binary search, so a 50-way lookup costs about what a 5-way one does;
other cases are tested in turn, each typed at compile time. Either way a
switch is faster than the equivalent C<if>/C<elsif> chain - several times
for numbers and ranges, tens of times for long string lookups (see
F<bench/switch.pl>).

=head3 Regex

Patterns - C<{% case /.../ %}> in a template and C<{% case =~ path %}>
from the data - are matched by Template::Stencil's own engine, not
Perl's. It takes a whitelist of Perl's syntax, with Perl's meaning:

    literals     escaped punctuation (\. \/ \\ ...), \t \n \r \f \e \a,
                 \0 \0oo \xHH \x{HHHH}
    classes      .  [...]  [^...]  \d \D \w \W \s \S (also in brackets)
    anchors      ^ $ \A \z \Z \b \B, with Perl's /m rules and its
                 "or before a final newline" rule for $ and \Z
    groups       ( ) (?: ) (?<name> ) - none capture;  a|b;  (?#...)
    quantifiers  * + ? {n} {n,} {n,m} {,m}, and their lazy forms
    flags        i m s x, after the closing slash

Write C<\/> for a slash inside a template pattern. Two deliberate
differences from Perl: C<\d \w \s> and C<\b> are ASCII-only (as under
Perl's C</a>), and C</i> folds ASCII letters only (C<é> does not match
C<É>). Everything else is refused when the pattern compiles, with a
message saying what and where: backreferences, lookaround, atomic groups,
possessive quantifiers, recursion, embedded code, conditionals, inline
modifiers such as C<(?i)> (put flags after the pattern), backtracking
verbs, C<\p{...}>, C<\G>, C<\K>, POSIX C<[[:alpha:]]>, a C<{> that is not
a quantifier, and a quantifier on an anchor.

The engine never backtracks. It runs every possible match at once, so a
match costs time proportional to the length of the subject for every
pattern - at most about a microsecond per character at the limits below -
and no pattern can send it exponential (see L</UNTRUSTED TEMPLATES>).
The limits are compile-time errors, never slow matches: a pattern of at
most 512 bytes, 256 states after C<{n,m}> is expanded, counts up to 255,
groups nested 32 deep, and 64 character classes.

=head2 Loops

    {% for item in items %} ... {% end %}
    {% for key, value in hash %} ... {% end %}

Arrays bind each element to the named variable. Hashes bind key and
value, iterating in sorted key order by default so output is
deterministic (C<< sort_keys => 0 >> restores raw hash order).
Iterating undef or an empty aggregate renders nothing. Inside a loop
the implicit C<loop> variable is in scope:

    loop.index    0-based index          loop.first   true on first
    loop.index1   1-based index          loop.last    true on last
    loop.size     total iterations       loop.even    parity of index1
    loop.key      current key (hash)     loop.odd     parity of index1

Loops nest arbitrarily; C<loop> always means the innermost. Capture an
outer loop before entering an inner one:

    {% for item in items %}
      {% set item_loop = loop %}
      {% for x in item.list %}
        {% item_loop.index %} / {% loop.index %}
      {% end %}
    {% end %}

=head2 Assignment

    {% set name = expr %}

The value is any expression from the grammar above. The binding lives
in the current block scope: a C<set> inside a C<for> body is fresh
each iteration and gone after C<{% end %}>; a C<set> inside an C<if>
branch dies with the branch; a top-level C<set> lasts to the end of
the template. Bindings shadow data without modifying it.

=head2 Includes

    {% include header.tmpl %}
    {% include header %}        # .tmpl appended when the name has no dot

The name is static, resolved against C<template_dir> and then the
working directory, with C<.tmpl> inferred as for L</render>. The included
template shares the current scope - it sees loop variables, C<set>
bindings and the root data exactly as the include site does. Includes
are compiled once, linked, and revalidate independently: editing an
include takes effect without recompiling its includers. Include cycles
are compile-time errors naming the cycle. Absolute paths and C<..>
segments are rejected.

=head2 Wrapper (layout)

    my $stencil = Template::Stencil->new(wrapper => 'wrapper.tmpl');

    # wrapper.tmpl
    # <html><body>{% content %}</body></html>

With a wrapper configured, C<render> runs the wrapper and
C<{% content %}> renders the requested template at that point - a
single pass into one buffer, no intermediate string. The wrapper sees
the same data. Override per render with
C<< { wrapper => 'other.tmpl' } >> or disable with
C<< { wrapper => undef } >>. A wrapper without C<{% content %}> is
refused; rendering a template containing C<{% content %}> directly is
a render error; C<{% content %}> runs exactly once.

=head2 Comments and literal braces

    {%# anything, up to the first closing percent-brace %}

Comments are stripped at compile time and may span lines; a comment
may contain C<{%> but not a close. A literal C<{%> in output is
written C<{%%}> (the empty tag). A bare C<%}> or C<}> in text needs no
escaping.

=head1 METHODS

=head2 new

    my $stencil = Template::Stencil->new(%options);
    my $stencil = Template::Stencil->new(\%options);

Builds an engine. Unknown option names croak. Options:

=over 4

=item template_dir => $dir

Base directory for file templates and includes. Must exist and be a
directory. Without it, only string templates (and cwd-relative paths)
work.

=item wrapper => $name

Default layout template; see L</Wrapper (layout)>.

=item filters => { name => sub { ... }, ... }

User filter registry; every value must be a coderef.

=item auto_escape => 1

HTML-escape output tags. Set to 0 to emit everything raw (C<raw> and
the C<html> filter still behave as documented). Default 1.

=item strict => 0

When true, rendering an undef/missing value croaks with the full path
and template location. Conditions and C<defined()> may still test
missing values freely; C<default(...)> can rescue a value before it
reaches output. Default 0.

=item cache => 1

Cache compiled templates. Setting 0 recompiles every render. Default 1.

=item cache_size => 256

Bound on cached string-keyed templates (LRU evicted). File templates
are not bounded. Must be a positive integer.

=item stat_ttl => 1

Seconds between mtime revalidations of cached file templates. C<0>
checks every render, a negative value never re-checks (production:
zero syscalls at steady state). Default 1.

=item sort_keys => 1

Deterministic sorted iteration for C<{% for k, v in hash %}>. Set 0
for raw hash order. Default 1.

=item chars => 0

Return an SvUTF8-flagged character string instead of the default
wire-ready UTF-8 bytes. See L</ENCODING>. Default 0.

=item files => 1

Set 0 for an engine that never reads a file: for templates a visitor
writes. A source is then always source, never a file's name, and
C<{% include %}>, C<{% content %}> and a wrapper are refused at compile
with the tag's line and column. C<template_dir> and C<wrapper> cannot
be given with it. See L</UNTRUSTED TEMPLATES>. Default 1.

=item pretty => 0

Post-format the rendered HTML: whitespace-only lines are removed, then
L<Eshu>'s C<indent_html> re-indents. Eshu is an B<optional> dependency
loaded on first use; requesting C<pretty> without it is an error,
never requesting it costs nothing. Roughly 1.5 microseconds per KB.
Default 0.

=back

=head2 render

    my $out = $stencil->render($template, \%data);
    my $out = $stencil->render($template, \%data, \%opts);

C<$template> is either template source or a file name: an argument
with no newline and no C<{%> that resolves to a file (under
C<template_dir>, or cwd-relative, with C<.tmpl> inference) renders the
file; anything else is treated as source. Rendering equal content from
string and file produces byte-identical output. With C<< files => 0 >>
every argument is source.

C<\%data> is the root scope hashref (optional; missing or undef means
empty). Anything else croaks. The data is never modified.

C<\%opts> overrides per render; unknown keys croak:

    wrapper => $name        use this wrapper (undef disables)
    strict  => 0|1          override strict for this render
    pretty  => 0|1          override pretty for this render

The return value is the render buffer itself - a fresh scalar each
call, safe to hand to a PSGI body arrayref.

Statically resolved calls (C<Template::Stencil::render($s, ...)>) are
rewritten at compile time by a call checker onto a direct C entry
point; method calls use the normal XS path. Both produce identical
results.

=head1 ENCODING

Encoding is the engine's job; callers never C<utf8::encode>. By
default C<render> returns B<wire-ready UTF-8 bytes>: UTF8-flagged
values pass through, unflagged (latin-1 repped) values and template
strings containing high bytes are upgraded automatically, and the
C<uri> filter percent-encodes UTF-8 bytes. C<length($out)> is
therefore the correct Content-Length. Template files are expected to
be UTF-8 (or ASCII) on disk: a file with non-ASCII text means exactly
what the same text means passed as a string, in its output and in its
comparisons (a file that is not valid UTF-8 is used byte for byte, as it
always was). For non-web use, C<< chars => 1 >> returns a flagged
character string instead.

=head1 ERRORS

All errors croak with the template name (or C<< <string> >>), a line
(and column for compile errors), and a message:

    Template::Stencil: templates/page.tmpl:12:5: unclosed 'if' block
    Template::Stencil: header.tmpl:2: undef value for 'user.name'

Errors inside an include or wrapper name the failing file, not the
page that pulled it in. Unclosed blocks report the opener's position;
mismatched constructs name both ends.

=head1 CONCURRENCY

One engine per interpreter is the model. Prefork servers (Hyperman)
simply construct the object before or after fork - a child inherits a
private copy either way. Under ithreads a cloned object lazily
rebuilds its own engine, with an empty cache, from its cloned options
on first use. No locks exist anywhere because nothing is shared.

=head1 C ABI

An XS module can render through the engine without a Perl frame in
between. F<include/st_abi.h> declares a function-pointer table with two
entries - C<engine_of>, which hands back the opaque engine behind a
blessed Template::Stencil object, and C<render>, which is the render
path minus the XS prologue and the croak. A template error arrives
through an out-parameter rather than as an exception, so a consumer can
turn one into its own error response.

The table is resolved at runtime through C<Template::Stencil::_abi_ptr>
and gated on its C<abi_version>, so there is no link-time coupling and
the two distributions upgrade independently; entries are only ever
appended. Reach the header with L<ExtUtils::Depends>:

    my $pkg = ExtUtils::Depends->new('My::Module', 'Template::Stencil');

Hold a reference to the B<object> and call C<engine_of> on each render
rather than caching the engine pointer: under ithreads a cloned object
drops its engine and rebuilds a fresh one lazily, so a cached handle
would outlive what it points at. The lookup is a walk of the object's
magic chain, which is cheap enough to mean that.

The returned SV belongs to the caller. Do not assign it to a plain
lexical and return that - perl may steal the buffer; store it where it
is going directly.

=head1 UNTRUSTED TEMPLATES

A template cannot run Perl: no method calls, no arithmetic, loops only
over the data, nesting bounded. But by default it can read files. A
one-line argument with no C<{%> that names a file renders that file, and
C<{% include name %}> reads C<name> from C<template_dir> or the working
directory, so a template a visitor wrote could print the application's
own source:

    $stencil->render('{% include lib/MyApp.pm %}', {});

Absolute paths and C<..> segments are refused, which keeps a template
inside the working directory, not out of it. For a template from
outside, build an engine with C<< files => 0 >>:

    my $sandbox = Template::Stencil->new(files => 0);
    $sandbox->render($visitor_source, $visitor_data);   # include refused

Patterns are the other thing to think about with a template from
outside: a C<{% case /.../ %}> is written by whoever wrote the template,
a C<{% case =~ path %}> comes from the data, and the string either is
matched against often comes from a request. A backtracking engine - Perl's
included - can be sent into exponential time by a pattern a few bytes long:
C<^(a+)+\1$> runs for longer than anyone will wait against a hundred
C<a>s, and a running Perl match cannot be interrupted. While this was being
built, Perl 5.38's own engine was also found to panic, to give a wrong
answer, and to loop forever, each on a string of a few characters with a
pattern of twenty bytes or less. Template::Stencil
never hands a pattern to Perl's engine. Its own (see L</Regex>) has no
backtracking to exploit: a match costs time linear in the subject for
every pattern, the size of a pattern is capped when it compiles, and the
constructs that need backtracking are refused. A visitor's pattern
against a visitor's string is bounded work.

Bound the source's length and the data's size yourself: the engine
bounds neither.

=head1 CAVEATS

=over 4

=item * Blessed references cannot be traversed in paths (no method
calls in templates) - v0.01 renders data.

=item * Empty unblessed aggregates are false in conditions; this is a
documented extension to Perl truthiness.

=item * Hash-loop key order is sorted bytewise by default.

=item * Reserved words (C<if unless elsif else end for set include raw
content in switch>) cannot be used in the first position of a tag or as
C<for>/C<set> binding names, though they work fine as data keys.
C<case> and C<default> are keywords only directly inside a switch, and
ordinary names everywhere else.

=item * Dynamic include names, wrapper chains, arithmetic in
expressions, context-aware (attribute/JS/URL) escaping, i18n and
streaming render are reserved hook points for later releases.

=back

=head1 SEE ALSO

L<Hyperman>, L<Template::Stencil::PSGI>, L<Eshu>, L<Switch::Declare>.

=head1 AUTHOR

LNATION <email@lnation.org>

=head1 BUGS

Please report any bugs or feature requests to
C<bug-template-stencil at rt.cpan.org>, or through the web interface
at L<https://rt.cpan.org/NoAuth/ReportBug.html?Queue=Template-Stencil>.

=head1 SUPPORT

You can find documentation for this module with the perldoc command.

    perldoc Template::Stencil

You can also look for information at:

=over 4

=item * RT: CPAN's request tracker (report bugs here)

L<https://rt.cpan.org/NoAuth/Bugs.html?Dist=Template-Stencil>

=item * Search CPAN

L<https://metacpan.org/release/Template-Stencil>

=back

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION <email@lnation.org>.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
