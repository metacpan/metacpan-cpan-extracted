package Text::MediaWiki::Parser::Tokenizer;

# Copyright (C) 2012-2025 Ben Kurtovic <ben.kurtovic@gmail.com>
# Copyright (C) 2026 Valerii Dundukov aka chicagoist <le.legioner@gmail.com>
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in
# all copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.

# Turns a string of wikicode into a flat list of tokens. This is a direct
# transliteration of mwparserfromhell/parser/tokenizer.py: the same stacks,
# the same contexts and, crucially, the same backtracking. Do not "improve"
# the control flow here; every quirk of the original is load-bearing.

use strict;
use warnings;
use utf8;
use feature 'unicode_strings';

use Text::MediaWiki::Parser::Contexts qw(%CTX);

# Lexical aliases: pad lookups instead of hash lookups in the hot path.
my $CTX_ARGUMENT = $CTX{ARGUMENT};
my $CTX_ARGUMENT_DEFAULT = $CTX{ARGUMENT_DEFAULT};
my $CTX_ARGUMENT_NAME = $CTX{ARGUMENT_NAME};
my $CTX_DL_TERM = $CTX{DL_TERM};
my $CTX_DOUBLE = $CTX{DOUBLE};
my $CTX_EXT_LINK = $CTX{EXT_LINK};
my $CTX_EXT_LINK_TITLE = $CTX{EXT_LINK_TITLE};
my $CTX_EXT_LINK_URI = $CTX{EXT_LINK_URI};
my $CTX_FAIL = $CTX{FAIL};
my $CTX_FAIL_NEXT = $CTX{FAIL_NEXT};
my $CTX_FAIL_ON_EQUALS = $CTX{FAIL_ON_EQUALS};
my $CTX_FAIL_ON_LBRACE = $CTX{FAIL_ON_LBRACE};
my $CTX_FAIL_ON_RBRACE = $CTX{FAIL_ON_RBRACE};
my $CTX_FAIL_ON_TEXT = $CTX{FAIL_ON_TEXT};
my $CTX_GL_HEADING = $CTX{GL_HEADING};
my $CTX_HAS_TEMPLATE = $CTX{HAS_TEMPLATE};
my $CTX_HAS_TEXT = $CTX{HAS_TEXT};
my $CTX_HEADING = $CTX{HEADING};
my $CTX_HEADING_LEVEL_1 = $CTX{HEADING_LEVEL_1};
my $CTX_HEADING_LEVEL_2 = $CTX{HEADING_LEVEL_2};
my $CTX_HEADING_LEVEL_3 = $CTX{HEADING_LEVEL_3};
my $CTX_HEADING_LEVEL_4 = $CTX{HEADING_LEVEL_4};
my $CTX_HEADING_LEVEL_5 = $CTX{HEADING_LEVEL_5};
my $CTX_HEADING_LEVEL_6 = $CTX{HEADING_LEVEL_6};
my $CTX_HTML_ENTITY = $CTX{HTML_ENTITY};
my $CTX_NO_EXT_LINKS = $CTX{NO_EXT_LINKS};
my $CTX_NO_WIKILINKS = $CTX{NO_WIKILINKS};
my $CTX_SAFETY_CHECK = $CTX{SAFETY_CHECK};
my $CTX_STYLE = $CTX{STYLE};
my $CTX_STYLE_BOLD = $CTX{STYLE_BOLD};
my $CTX_STYLE_ITALICS = $CTX{STYLE_ITALICS};
my $CTX_STYLE_PASS_AGAIN = $CTX{STYLE_PASS_AGAIN};
my $CTX_STYLE_SECOND_PASS = $CTX{STYLE_SECOND_PASS};
my $CTX_TABLE = $CTX{TABLE};
my $CTX_TABLE_CELL_LINE_CONTEXTS = $CTX{TABLE_CELL_LINE_CONTEXTS};
my $CTX_TABLE_CELL_OPEN = $CTX{TABLE_CELL_OPEN};
my $CTX_TABLE_CELL_STYLE = $CTX{TABLE_CELL_STYLE};
my $CTX_TABLE_OPEN = $CTX{TABLE_OPEN};
my $CTX_TABLE_ROW_OPEN = $CTX{TABLE_ROW_OPEN};
my $CTX_TABLE_TD_LINE = $CTX{TABLE_TD_LINE};
my $CTX_TABLE_TH_LINE = $CTX{TABLE_TH_LINE};
my $CTX_TAG = $CTX{TAG};
my $CTX_TAG_ATTR = $CTX{TAG_ATTR};
my $CTX_TAG_BODY = $CTX{TAG_BODY};
my $CTX_TAG_CLOSE = $CTX{TAG_CLOSE};
my $CTX_TAG_OPEN = $CTX{TAG_OPEN};
my $CTX_TEMPLATE = $CTX{TEMPLATE};
my $CTX_TEMPLATE_NAME = $CTX{TEMPLATE_NAME};
my $CTX_TEMPLATE_PARAM_KEY = $CTX{TEMPLATE_PARAM_KEY};
my $CTX_TEMPLATE_PARAM_VALUE = $CTX{TEMPLATE_PARAM_VALUE};
my $CTX_UNSAFE = $CTX{UNSAFE};
my $CTX_WIKILINK = $CTX{WIKILINK};
my $CTX_WIKILINK_TEXT = $CTX{WIKILINK_TEXT};
my $CTX_WIKILINK_TITLE = $CTX{WIKILINK_TITLE};

use Text::MediaWiki::Parser::Definitions qw(
    %HTML_ENTITIES
    get_html_tag is_parsable is_single is_single_only is_scheme
);

our $VERSION = '0.003';

my $MAX_DEPTH = 100;

# Sentinels standing in for positions before the start and past the end.
our ($START, $END);
{
    my $start_name = 'START';
    my $end_name   = 'END';
    $START = bless \$start_name, __PACKAGE__ . '::Sentinel';
    $END   = bless \$end_name,   __PACKAGE__ . '::Sentinel';
}

# Raised (and caught) internally whenever the current tokenization route turns
# out to be invalid. Carries the context that failed, which callers inspect.
package Text::MediaWiki::Parser::Tokenizer::BadRoute;

sub new {
    my ($class, $context) = @_;
    return bless { context => $context || 0 }, $class;
}

sub context { $_[0]{context} }

package Text::MediaWiki::Parser::Tokenizer;

my %MARKERS = map { $_ => 1 }
    ('{', '}', '[', ']', '<', '>', '|', '=', '&', "'", '"', '#', '*', ';',
     ':', '/', '-', '!', "\n", '\\');

my %URISCHEME = map { $_ => 1 }
    split //, 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+.-';

my $SPLIT_RE     = qr/([{}|=&'#*;:\/"!\[\]<>-]|\\|\n)/;
my $TAG_SPLITTER = qr/([\s"'\\]+)/;

my @FREE_PUNCT = (',', ';', '\\', '.', ':', '!', '?', ')');

# Contexts of an HTML open tag being parsed (mirrors _TagOpenData.CX_*).
my %CX = (
    NAME        => 1 << 0,
    ATTR_READY  => 1 << 1,
    ATTR_NAME   => 1 << 2,
    ATTR_VALUE  => 1 << 3,
    QUOTED      => 1 << 4,
    NOTE_SPACE  => 1 << 5,
    NOTE_EQUALS => 1 << 6,
    NOTE_QUOTE  => 1 << 7,
);
my $CX_NAME = $CX{NAME};
my $CX_ATTR_READY = $CX{ATTR_READY};
my $CX_ATTR_NAME = $CX{ATTR_NAME};
my $CX_ATTR_VALUE = $CX{ATTR_VALUE};
my $CX_QUOTED = $CX{QUOTED};
my $CX_NOTE_SPACE = $CX{NOTE_SPACE};
my $CX_NOTE_EQUALS = $CX{NOTE_EQUALS};
my $CX_NOTE_QUOTE = $CX{NOTE_QUOTE};

sub new {
    my ($class) = @_;
    return bless [ [], 0, [], undef, 0, 0, {}, 0 ], $class;
}

sub _push {
    my ($self, $context) = @_;
    $context = 0 unless defined $context;
    my $ident = $self->[1] . ':' . $context;
    if ($self->[6]{$ident}) {
        die Text::MediaWiki::Parser::Tokenizer::BadRoute->new($context);
    }
    push @{ $self->[2] }, [ [], $context, [], $ident ];
    $self->[3] = $self->[2][-1];
    $self->[5]++;
    return;
}

sub _push_textbuffer {
    my $self = shift;
    my $buf = $self->[3][2];
    if (@$buf) {
        push @{ $self->[3][0] }, [ 'Text', join('', @$buf) ];
        $self->[3][2] = [];
    }
    return;
}

sub _pop {
    my ($self, $keep_context) = @_;
    my $frame = $self->[3];
    my $buf   = $frame->[2];
    if (@$buf) {
        push @{ $frame->[0] }, [ 'Text', join('', @$buf) ];
        $frame->[2] = [];
    }
    $self->[5]--;
    $frame = pop @{ $self->[2] };
    my $new = $self->[3] = $self->[2][-1];
    $new->[1] = $frame->[1] if $keep_context;
    return $frame->[0];
}

sub _can_recurse { $_[0][5] < $MAX_DEPTH }

sub _memoize_bad_route {
    my $self = shift;
    $self->[6]{ $self->[3][3] } = 1;
    return;
}

sub _fail_route {
    my $self = shift;
    my $context = $self->[3][1];
    $self->_memoize_bad_route;
    $self->_pop;
    die Text::MediaWiki::Parser::Tokenizer::BadRoute->new($context);
}

sub _emit {
    my ($self, $tok) = @_;
    my $frame = $self->[3];
    my $buf = $frame->[2];
    if (@$buf) {
        push @{ $frame->[0] }, [ 'Text', join('', @$buf) ];
        $frame->[2] = [];
    }
    push @{ $frame->[0] }, $tok;
    return;
}

sub _emit_first {
    my ($self, $tok) = @_;
    my $frame = $self->[3];
    my $buf = $frame->[2];
    if (@$buf) {
        push @{ $frame->[0] }, [ 'Text', join('', @$buf) ];
        $frame->[2] = [];
    }
    unshift @{ $frame->[0] }, $tok;
    return;
}

sub _emit_text {
    push @{ $_[0][3][2] }, $_[1];
    return;
}

sub _emit_all {
    my ($self, $tokenlist) = @_;
    my $frame = $self->[3];
    my $buf = $frame->[2];
    if (@$tokenlist && $tokenlist->[0][0] eq 'Text') {
        push @$buf, (shift @$tokenlist)->[1];
    }
    if (@$buf) {
        push @{ $frame->[0] }, [ 'Text', join('', @$buf) ];
        $frame->[2] = [];
    }
    push @{ $frame->[0] }, @$tokenlist;
    return;
}

sub _emit_text_then_stack {
    my ($self, $text) = @_;
    my $stack = $self->_pop;
    push @{ $self->[3][2] }, $text;
    $self->_emit_all($stack) if @$stack;
    $self->[1]--;
    return;
}

sub _read {
    my $self = shift;
    my $index = $self->[1] + (@_ ? $_[0] : 0);
    return $START if $index < 0;
    my $char = $self->[0][$index];
    return $char if defined $char;
    $self->_fail_route if @_ > 1 && $_[1];
    return $END;
}

sub _parse_template {
    my ($self, $has_content) = @_;
    my $reset = $self->[1];
    my $context = $CTX_TEMPLATE_NAME;
    $context |= $CTX_HAS_TEMPLATE if $has_content;
    my $template;
    my $ok = eval { $template = $self->_parse($context, 1); 1 };
    unless ($ok) {
        my $err = $@;
        $self->[1] = $reset;
        die $err;
    }
    $self->_emit_first([ 'TemplateOpen' ]);
    $self->_emit_all($template);
    $self->_emit([ 'TemplateClose' ]);
    return;
}

sub _parse_argument {
    my $self = shift;
    my $reset = $self->[1];
    my $argument;
    my $ok = eval { $argument = $self->_parse($CTX_ARGUMENT_NAME, 1); 1 };
    unless ($ok) {
        my $err = $@;
        $self->[1] = $reset;
        die $err;
    }
    $self->_emit_first([ 'ArgumentOpen' ]);
    $self->_emit_all($argument);
    $self->_emit([ 'ArgumentClose' ]);
    return;
}

sub _parse_template_or_argument {
    my $self = shift;
    $self->[1] += 2;
    my $braces = 2;
    while (1) {
        my $r = $self->_read();
        last if ref($r) || $r ne '{';
        $self->[1]++;
        $braces++;
    }
    my $has_content = 0;
    $self->_push(0);

    while ($braces) {
        if ($braces == 1) {
            return $self->_emit_text_then_stack('{');
        }
        if ($braces == 2) {
            my $ok = eval { $self->_parse_template($has_content); 1 };
            return $self->_emit_text_then_stack('{{') unless $ok;
            last;
        }
        my $ok = eval { $self->_parse_argument(); 1 };
        if ($ok) {
            $braces -= 3;
        } else {
            my $ok2 = eval { $self->_parse_template($has_content); 1 };
            return $self->_emit_text_then_stack('{' x $braces) unless $ok2;
            $braces -= 2;
        }
        if ($braces) {
            $has_content = 1;
            $self->[1]++;
        }
    }

    $self->_emit_all($self->_pop());
    if ($self->[3][1] & $CTX_FAIL_NEXT) {
        $self->[3][1] ^= $CTX_FAIL_NEXT;
    }
    return;
}

sub _handle_template_param {
    my $self = shift;
    if ($self->[3][1] & $CTX_TEMPLATE_NAME) {
        unless ($self->[3][1] & ($CTX_HAS_TEXT | $CTX_HAS_TEMPLATE)) {
            $self->_fail_route;
        }
        $self->[3][1] ^= $CTX_TEMPLATE_NAME;
    } elsif ($self->[3][1] & $CTX_TEMPLATE_PARAM_VALUE) {
        $self->[3][1] ^= $CTX_TEMPLATE_PARAM_VALUE;
    } else {
        $self->_emit_all($self->_pop);
    }
    $self->[3][1] |= $CTX_TEMPLATE_PARAM_KEY;
    $self->_emit([ 'TemplateParamSeparator' ]);
    $self->_push($self->[3][1]);
    return;
}

sub _handle_template_param_value {
    my $self = shift;
    $self->_emit_all($self->_pop);
    $self->[3][1] ^= $CTX_TEMPLATE_PARAM_KEY;
    $self->[3][1] |= $CTX_TEMPLATE_PARAM_VALUE;
    $self->_emit([ 'TemplateParamEquals' ]);
    return;
}

sub _handle_template_end {
    my $self = shift;
    if ($self->[3][1] & $CTX_TEMPLATE_NAME) {
        unless ($self->[3][1] & ($CTX_HAS_TEXT | $CTX_HAS_TEMPLATE)) {
            $self->_fail_route;
        }
    } elsif ($self->[3][1] & $CTX_TEMPLATE_PARAM_KEY) {
        $self->_emit_all($self->_pop);
    }
    $self->[1]++;
    return $self->_pop;
}

sub _handle_argument_separator {
    my $self = shift;
    $self->[3][1] ^= $CTX_ARGUMENT_NAME;
    $self->[3][1] |= $CTX_ARGUMENT_DEFAULT;
    $self->_emit([ 'ArgumentSeparator' ]);
    return;
}

sub _handle_argument_end {
    my $self = shift;
    $self->[1] += 2;
    return $self->_pop;
}

sub _parse_wikilink {
    my $self = shift;
    my $reset = $self->[1] + 1;
    $self->[1] += 2;

    my ($link, $extra);
    my $ok = eval { ($link, $extra) = $self->_really_parse_external_link(1); 1 };
    if ($ok) {
        if ($self->[3][1] & $CTX_EXT_LINK_TITLE) {
            # An external link that looks like a wikilink, inside an external
            # link, is parsed as text:
            $self->[1] = $reset;
            push @{ $self->[3][2] }, '[[';
            return;
        }
        push @{ $self->[3][2] }, '[';
        $self->_emit([ 'ExternalLinkOpen', 1 ]);
        $self->_emit_all($link);
        $self->_emit([ 'ExternalLinkClose' ]);
        return;
    }

    $self->[1] = $reset + 1;
    my $wikilink;
    my $ok2 = eval { $wikilink = $self->_parse($CTX_WIKILINK_TITLE, 1); 1 };
    if ($ok2) {
        $self->_emit([ 'WikilinkOpen' ]);
        $self->_emit_all($wikilink);
        $self->_emit([ 'WikilinkClose' ]);
        return;
    }

    $self->[1] = $reset;
    push @{ $self->[3][2] }, '[[';
    return;
}

sub _handle_wikilink_separator {
    my $self = shift;
    $self->[3][1] ^= $CTX_WIKILINK_TITLE;
    $self->[3][1] |= $CTX_WIKILINK_TEXT;
    $self->_emit([ 'WikilinkSeparator' ]);
    return;
}

sub _handle_wikilink_end {
    my $self = shift;
    $self->[1]++;
    return $self->_pop;
}

sub _parse_bracketed_uri_scheme {
    my $self = shift;
    $self->_push($CTX_EXT_LINK_URI);
    if ($self->_read() eq '/' && $self->_read(1) eq '/') {
        push @{ $self->[3][2] }, '//';
        $self->[1] += 2;
        return;
    }

    my $scheme = '';
    while (1) {
        my $this = $self->_read();
        last if ref($this);
        my $valid = 1;
        for my $char (split //, $this) {
            unless ($URISCHEME{$char}) { $valid = 0; last }
        }
        last unless $valid;
        $scheme .= $this;
        push @{ $self->[3][2] }, $this;
        $self->[1]++;
    }
    $self->_fail_route unless $self->_read() eq ':';
    push @{ $self->[3][2] }, ':';
    $self->[1]++;
    my $slashes = ($self->_read() eq '/' && $self->_read(1) eq '/') ? 1 : 0;
    if ($slashes) {
        push @{ $self->[3][2] }, '//';
        $self->[1] += 2;
    }
    $self->_fail_route unless is_scheme($scheme, $slashes);
    return;
}

sub _parse_free_uri_scheme {
    my $self = shift;
    my @scheme;
    my $buf = $self->[3][2];
    my $stop = 0;

    OUTER:
    for (my $ci = $#$buf; $ci >= 0; $ci--) {
        my $chunk = $buf->[$ci];
        my @chars = split //, $chunk;
        for (my $i = $#chars; $i >= 0; $i--) {
            my $char = $chars[$i];
            last OUTER if $char =~ /\W/;
            unless ($URISCHEME{$char}) {
                die Text::MediaWiki::Parser::Tokenizer::BadRoute->new(0);
            }
            push @scheme, $char;
        }
    }

    my $scheme = join '', reverse @scheme;
    my $slashes = ($self->_read() eq '/' && $self->_read(1) eq '/') ? 1 : 0;
    unless (is_scheme($scheme, $slashes)) {
        die Text::MediaWiki::Parser::Tokenizer::BadRoute->new(0);
    }
    $self->_push($self->[3][1] | $CTX_EXT_LINK_URI);
    push @{ $self->[3][2] }, $scheme;
    push @{ $self->[3][2] }, ':';
    if ($slashes) {
        push @{ $self->[3][2] }, '//';
        $self->[1] += 2;
    }
    return;
}

sub _in_list {
    my ($needle, $list) = @_;
    for my $item (@$list) {
        return 1 if $needle eq $item;
    }
    return 0;
}

sub _handle_free_link_text {
    my ($self, $punct, $tail, $this) = @_;
    if (index($this, '(') >= 0 && _in_list(')', $punct)) {
        # ')' is no longer valid punctuation
        my @copy = @$punct;
        pop @copy;
        $punct = \@copy;
    }
    if (_ends_with_any($this, $punct)) {
        my $i;
        my $broke = 0;
        for ($i = length($this) - 1; $i > 0; $i--) {
            unless (_in_list(substr($this, $i - 1, 1), $punct)) {
                $broke = 1;
                last;
            }
        }
        $i = 0 unless $broke;
        my $stripped = substr($this, 0, $i);
        if (length($stripped) && length($tail)) {
            push @{ $self->[3][2] }, $tail;
            $tail = '';
        }
        $tail .= substr($this, $i);
        $this = $stripped;
    } elsif (length $tail) {
        push @{ $self->[3][2] }, $tail;
        $tail = '';
    }
    push @{ $self->[3][2] }, $this;
    return ($punct, $tail);
}

sub _ends_with_any {
    my ($text, $suffixes) = @_;
    for my $suffix (@$suffixes) {
        next unless length $suffix;
        return 1 if length($text) >= length($suffix)
            && substr($text, -length($suffix)) eq $suffix;
    }
    return 0;
}

sub _is_uri_end {
    my ($self, $this, $nxt) = @_;
    my $after = $self->_read(2);
    my $ctx = $self->[3][1];
    return 1 if ref($this);
    return 1 if $this eq "\n"
        || $this eq '[' || $this eq ']'
        || $this eq '<' || $this eq '>'
        || $this eq '"';
    return 1 if index($this, ' ') >= 0;
    return 1 if $this eq "'" && !ref($nxt) && $nxt eq "'";
    return 1 if $this eq '|' && ($ctx & $CTX_TEMPLATE);
    return 1 if $this eq '=' && ($ctx & ($CTX_TEMPLATE_PARAM_KEY | $CTX_HEADING));
    return 1 if $this eq '}' && !ref($nxt) && $nxt eq '}' && ($ctx & $CTX_TEMPLATE);
    return 1 if $this eq '}' && !ref($nxt) && $nxt eq '}'
        && !ref($after) && $after eq '}' && ($ctx & $CTX_ARGUMENT);
    return 0;
}

sub _really_parse_external_link {
    my ($self, $brackets) = @_;
    my ($invalid, $punct);
    if ($brackets) {
        $self->_parse_bracketed_uri_scheme();
        $invalid = { "\n" => 1, ' ' => 1, ']' => 1 };
        $punct = [];
    } else {
        $self->_parse_free_uri_scheme();
        $invalid = { "\n" => 1, ' ' => 1, '[' => 1, ']' => 1 };
        $punct = [@FREE_PUNCT];
    }

    my $this = $self->_read();
    $self->_fail_route if ref($this) || $invalid->{ substr($this, 0, 1) };
    my $tail = '';

    while (1) {
        $this = $self->_read();
        my $nxt = $self->_read(1);

        if (!ref($this) && $this eq '&') {
            if (length $tail) {
                push @{ $self->[3][2] }, $tail;
                $tail = '';
            }
            $self->_parse_entity();
        } elsif (!ref($this) && $this eq '<' && !ref($nxt) && $nxt eq '!'
            && $self->_read(2) eq '-' && $self->_read(3) eq '-') {
            if (length $tail) {
                push @{ $self->[3][2] }, $tail;
                $tail = '';
            }
            $self->_parse_comment();
        } elsif (!ref($this) && $this eq '{' && !ref($nxt) && $nxt eq '{'
            && $self->[5] < $MAX_DEPTH) {
            if (length $tail) {
                push @{ $self->[3][2] }, $tail;
                $tail = '';
            }
            $self->_parse_template_or_argument();
        } elsif ($brackets) {
            $self->_fail_route if ref($this) || $this eq "\n";
            return ($self->_pop, undef) if !ref($this) && $this eq ']';
            if ($self->_is_uri_end($this, $nxt)) {
                if (!ref($this) && index($this, ' ') >= 0) {
                    my ($before, $after) = split / /, $this, 2;
                    push @{ $self->[3][2] }, $before;
                    $self->_emit([ 'ExternalLinkSeparator' ]);
                    $self->_emit_text($after) if length $after;
                    $self->[1]++;
                } else {
                    $self->_emit([ 'ExternalLinkSeparator', 1 ]);
                }
                $self->[3][1] ^= $CTX_EXT_LINK_URI;
                $self->[3][1] |= $CTX_EXT_LINK_TITLE;
                return ($self->_parse(0, 0), undef);
            }
            push @{ $self->[3][2] }, $this;
        } else {
            if ($self->_is_uri_end($this, $nxt)) {
                if (!ref($this) && index($this, ' ') >= 0) {
                    my ($before, $after) = split / /, $this, 2;
                    ($punct, $tail) = $self->_handle_free_link_text($punct, $tail, $before);
                    $tail .= ' ' . ($after // '');
                } else {
                    $self->[1]--;
                }
                return ($self->_pop, $tail);
            }
            ($punct, $tail) = $self->_handle_free_link_text($punct, $tail, $this);
        }
        $self->[1]++;
    }
}

sub _remove_uri_scheme_from_textbuffer {
    my ($self, $scheme) = @_;
    my $length = length $scheme;
    my $buf = $self->[3][2];
    while ($length) {
        my $last = $buf->[-1];
        if ($length < length $last) {
            $buf->[-1] = substr($last, 0, length($last) - $length);
            last;
        }
        $length -= length $last;
        pop @$buf;
    }
    return;
}

sub _parse_external_link {
    my ($self, $brackets) = @_;
    if (($self->[3][1] & $CTX_NO_EXT_LINKS) || $self->[5] >= $MAX_DEPTH) {
        if (!$brackets && ($self->[3][1] & $CTX_DL_TERM)) {
            $self->_handle_dl_term();
        } else {
            push @{ $self->[3][2] }, $self->_read();
        }
        return;
    }

    my $reset = $self->[1];
    $self->[1]++;
    my ($link, $extra);
    my $ok = eval { ($link, $extra) = $self->_really_parse_external_link($brackets); 1 };
    unless ($ok) {
        $self->[1] = $reset;
        if (!$brackets && ($self->[3][1] & $CTX_DL_TERM)) {
            $self->_handle_dl_term();
        } else {
            push @{ $self->[3][2] }, $self->_read();
        }
        return;
    }

    unless ($brackets) {
        my $first = $link->[0];
        my $scheme = $first->[0] eq 'Text'
            ? (split /:/, $first->[1], 2)[0]
            : '';
        $self->_remove_uri_scheme_from_textbuffer($scheme);
    }
    $self->_emit([ 'ExternalLinkOpen', $brackets ? 1 : 0 ]);
    $self->_emit_all($link);
    $self->_emit([ 'ExternalLinkClose' ]);
    $self->_emit_text($extra) if $extra;
    return;
}

sub _parse_heading {
    my $self = shift;
    $self->[4] |= $CTX_GL_HEADING;
    my $reset = $self->[1];
    $self->[1]++;
    my $best = 1;
    while (1) {
        my $r = $self->_read();
        last if ref($r) || $r ne '=';
        $best++;
        $self->[1]++;
    }
    my $shift = $best - 1 > 5 ? 5 : $best - 1;
    my $context = $CTX_HEADING_LEVEL_1 << $shift;

    my ($title, $level);
    my $ok = eval { ($title, $level) = $self->_parse($context, 1); 1 };
    if ($ok) {
        $self->_emit([ 'HeadingStart', $level ]);
        $self->_emit_text('=' x ($best - $level)) if $level < $best;
        $self->_emit_all($title);
        $self->_emit([ 'HeadingEnd' ]);
    } else {
        $self->[1] = $reset + $best - 1;
        push @{ $self->[3][2] }, '=' x $best;
    }
    $self->[4] ^= $CTX_GL_HEADING;
    return;
}

sub _handle_heading_end {
    my $self = shift;
    my $reset = $self->[1];
    $self->[1]++;
    my $best = 1;
    while (1) {
        my $r = $self->_read();
        last if ref($r) || $r ne '=';
        $best++;
        $self->[1]++;
    }
    my $current = int(log($self->[3][1] / $CTX_HEADING_LEVEL_1) / log(2)) + 1;
    my $capped  = $best < 6 ? $best : 6;
    my $level   = $current < $capped ? $current : $capped;

    my ($after, $after_level);
    my $ok = eval { ($after, $after_level) = $self->_parse($self->[3][1], 1); 1 };
    if ($ok) {
        push @{ $self->[3][2] }, '=' x $best;
        $self->_emit_all($after);
        return ($self->_pop, $after_level);
    }

    $self->_emit_text('=' x ($best - $level)) if $level < $best;
    $self->[1] = $reset + $best - 1;
    return ($self->_pop, $level);
}

sub _really_parse_entity {
    my $self = shift;
    $self->_emit([ 'HTMLEntityStart' ]);
    $self->[1]++;

    my $this = $self->_read(0, 1);
    my ($numeric, $hexadecimal) = (0, 0);
    if ($this eq '#') {
        $numeric = 1;
        $self->_emit([ 'HTMLEntityNumeric' ]);
        $self->[1]++;
        $this = $self->_read(0, 1);
        if (lc(substr($this, 0, 1)) eq 'x') {
            $hexadecimal = 1;
            $self->_emit([ 'HTMLEntityHex', substr($this, 0, 1) ]);
            $this = substr($this, 1);
            $self->_fail_route unless length $this;
        }
    }

    my $valid = $hexadecimal ? '0123456789abcdefABCDEF' : '0123456789';
    if (!$numeric && !$hexadecimal) {
        $valid .= 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ';
    }
    for my $char (split //, $this) {
        $self->_fail_route if index($valid, $char) < 0;
    }

    $self->[1]++;
    $self->_fail_route unless $self->_read() eq ';';
    if ($numeric) {
        my $digits = $this;
        $digits =~ s/^0+(?=.)//;
        my $test;
        if ($hexadecimal) {
            $self->_fail_route if length($digits) > 6;
            $test = hex($digits);
        } else {
            $self->_fail_route if length($digits) > 7;
            $test = $digits + 0;
        }
        $self->_fail_route if $test < 1 || $test > 0x10FFFF;
    } else {
        $self->_fail_route unless exists $HTML_ENTITIES{$this};
    }

    $self->_emit([ 'Text', $this ]);
    $self->_emit([ 'HTMLEntityEnd' ]);
    return;
}

sub _parse_entity {
    my $self = shift;
    my $reset = $self->[1];
    my $ok = eval {
        $self->_push($CTX_HTML_ENTITY);
        $self->_really_parse_entity();
        1;
    };
    if ($ok) {
        $self->_emit_all($self->_pop);
    } else {
        $self->[1] = $reset;
        push @{ $self->[3][2] }, $self->_read();
    }
    return;
}

sub _parse_comment {
    my $self = shift;
    $self->[1] += 4;
    my $reset = $self->[1] - 1;
    $self->_push(0);
    while (1) {
        my $this = $self->_read();
        if (ref $this) {
            $self->_pop;
            $self->[1] = $reset;
            push @{ $self->[3][2] }, '<!--';
            return;
        }
        if ($this eq '-' && $self->_read(1) eq '-' && $self->_read(2) eq '>') {
            $self->_emit_first([ 'CommentStart' ]);
            $self->_emit([ 'CommentEnd' ]);
            $self->_emit_all($self->_pop);
            $self->[1] += 2;
            if ($self->[3][1] & $CTX_FAIL_NEXT) {
                # _verify_safe() sets this flag while parsing a template or a
                # link when it meets what might be a comment; unset it so that
                # _verify_safe() knows it was right:
                $self->[3][1] ^= $CTX_FAIL_NEXT;
            }
            return;
        }
        push @{ $self->[3][2] }, $this;
        $self->[1]++;
    }
}

sub _new_tag_data {
    return {
        context => $CX_NAME,
        padding => { first => '', before_eq => '', after_eq => '' },
        quoter  => undef,
        reset   => 0,
    };
}

sub _push_tag_buffer {
    my ($self, $data) = @_;
    if ($data->{context} & $CX_QUOTED) {
        $self->_emit_first([ 'TagAttrQuote', $data->{quoter} ]);
        $self->_emit_all($self->_pop);
    }
    my $buf = $data->{padding};
    $self->_emit_first([
        'TagAttrStart',
        $buf->{first}, $buf->{before_eq}, $buf->{after_eq},
    ]);
    $self->_emit_all($self->_pop);
    $buf->{first}     = '';
    $buf->{before_eq} = '';
    $buf->{after_eq}  = '';
    return;
}

sub _handle_tag_space {
    my ($self, $data, $text) = @_;
    my $ctx = $data->{context};
    my $end_of_value = ($ctx & $CX_ATTR_VALUE)
        && !($ctx & ($CX_QUOTED | $CX_NOTE_QUOTE));

    if ($end_of_value || (($ctx & $CX_QUOTED) && ($ctx & $CX_NOTE_SPACE))) {
        $self->_push_tag_buffer($data);
        $data->{context} = $CX_ATTR_READY;
    } elsif ($ctx & $CX_NOTE_SPACE) {
        $data->{context} = $CX_ATTR_READY;
    } elsif ($ctx & $CX_ATTR_NAME) {
        $data->{context} |= $CX_NOTE_EQUALS;
        $data->{padding}{before_eq} .= $text;
    }

    if (($ctx & $CX_QUOTED) && !($ctx & $CX_NOTE_SPACE)) {
        push @{ $self->[3][2] }, $text;
    } elsif ($data->{context} & $CX_ATTR_READY) {
        $data->{padding}{first} .= $text;
    } elsif ($data->{context} & $CX_ATTR_VALUE) {
        $data->{padding}{after_eq} .= $text;
    }
    return;
}

sub _handle_tag_text {
    my ($self, $text) = @_;
    my $nxt = $self->_read(1);
    if ($self->[5] >= $MAX_DEPTH || !$MARKERS{$text}) {
        push @{ $self->[3][2] }, $text;
    } elsif ($text eq '{' && !ref($nxt) && $nxt eq '{') {
        $self->_parse_template_or_argument();
    } elsif ($text eq '[' && !ref($nxt) && $nxt eq '[') {
        $self->_parse_wikilink();
    } elsif ($text eq '<') {
        $self->_parse_tag();
    } else {
        push @{ $self->[3][2] }, $text;
    }
    return;
}

sub _handle_tag_data {
    my ($self, $data, $text) = @_;
    for my $chunk (split $TAG_SPLITTER, $text) {
        next unless length $chunk;

        if ($data->{context} & $CX_NAME) {
            if ($MARKERS{$chunk} || $chunk =~ /\A\s*\z/) {
                $self->_fail_route;    # Tags must start with text, not spaces
            }
            $data->{context} = $CX_NOTE_SPACE;
        } elsif ($chunk =~ /\A\s*\z/) {
            $self->_handle_tag_space($data, $chunk);
            next;
        } elsif ($data->{context} & $CX_NOTE_SPACE) {
            if ($data->{context} & $CX_QUOTED) {
                $data->{context} = $CX_ATTR_VALUE;
                $self->_memoize_bad_route;
                $self->_pop;
                $self->[1] = $data->{reset} - 1;    # auto-incremented
                return;
            }
            $self->_fail_route;
        } elsif ($data->{context} & $CX_ATTR_READY) {
            $data->{context} = $CX_ATTR_NAME;
            $self->_push($CTX_TAG_ATTR);
        } elsif ($data->{context} & $CX_ATTR_NAME) {
            if ($chunk eq '=') {
                $data->{context} = $CX_ATTR_VALUE | $CX_NOTE_QUOTE;
                $self->_emit([ 'TagAttrEquals' ]);
                next;
            }
            if ($data->{context} & $CX_NOTE_EQUALS) {
                $self->_push_tag_buffer($data);
                $data->{context} = $CX_ATTR_NAME;
                $self->_push($CTX_TAG_ATTR);
            }
        } else {    # CX_ATTR_VALUE
            my $escaped = $self->_read(-1) eq '\\' && $self->_read(-2) ne '\\';
            if ($data->{context} & $CX_NOTE_QUOTE) {
                $data->{context} ^= $CX_NOTE_QUOTE;
                if (($chunk eq q{"} || $chunk eq q{'}) && !$escaped) {
                    $data->{context} |= $CX_QUOTED;
                    $data->{quoter} = $chunk;
                    $data->{reset}  = $self->[1];
                    my $ok = eval { $self->_push($self->[3][1]); 1 };
                    unless ($ok) {
                        # Already failed to parse this as a quoted string
                        $data->{context} = $CX_ATTR_VALUE;
                        $self->[1]--;
                        return;
                    }
                    next;
                }
            } elsif ($data->{context} & $CX_QUOTED) {
                if ($chunk eq $data->{quoter} && !$escaped) {
                    $data->{context} |= $CX_NOTE_SPACE;
                    next;
                }
            }
        }
        $self->_handle_tag_text($chunk);
    }
    return;
}

sub _handle_tag_close_open {
    my ($self, $data, $type) = @_;
    if ($data->{context} & ($CX_ATTR_NAME | $CX_ATTR_VALUE)) {
        $self->_push_tag_buffer($data);
    }
    $self->_emit(do {
        my $padding = $data->{padding}{first};
        $type eq 'TagCloseOpen'
            ? [ 'TagCloseOpen',      undef, $padding ]
            : [ 'TagCloseSelfclose', $padding ];
    });
    $self->[1]++;
    return;
}

sub _handle_tag_open_close {
    my $self = shift;
    $self->_emit([ 'TagOpenClose' ]);
    $self->_push($CTX_TAG_CLOSE);
    $self->[1]++;
    return;
}

sub _strip_tag_text {
    my ($text) = @_;
    $text =~ s/\s+\z//;
    return lc $text;
}

sub _handle_tag_close_close {
    my $self = shift;
    my $closing = $self->_pop;
    my $stack = $self->[3][0];
    my $ok = @$closing == 1
        && ($closing->[0][0] // '') eq 'Text'
        && _strip_tag_text($closing->[0][1]) eq _strip_tag_text($stack->[1][1]);
    $self->_fail_route unless $ok;
    $self->_emit_all($closing);
    $self->_emit([ 'TagCloseClose' ]);
    return $self->_pop;
}

sub _handle_blacklisted_tag {
    my $self = shift;
    my $stack = $self->[3][0];
    while (1) {
        my $this = $self->_read();
        my $nxt  = $self->_read(1);
        if (ref $this) {
            $self->_fail_route;
        } elsif ($this eq '<' && !ref($nxt) && $nxt eq '/') {
            $self->[1] += 3;
            my $ok = !ref($self->_read()) && $self->_read() eq '>'
                && _strip_tag_text($self->_read(-1)) eq _strip_tag_text($stack->[1][1]);
            unless ($ok) {
                $self->[1]--;
                push @{ $self->[3][2] }, '</';
                next;
            }
            $self->_emit([ 'TagOpenClose' ]);
            push @{ $self->[3][2] }, $self->_read(-1);
            $self->_emit([ 'TagCloseClose' ]);
            return $self->_pop;
        } elsif ($this eq '&') {
            $self->_parse_entity();
        } else {
            push @{ $self->[3][2] }, $this;
        }
        $self->[1]++;
    }
}

sub _handle_single_only_tag_end {
    my $self = shift;
    my $padding = (pop @{ $self->[3][0] })->[2];
    $self->_emit([ 'TagCloseSelfclose', $padding, 1 ]);
    $self->[1]--;    # Offset displacement done by _handle_tag_close_open
    return $self->_pop;
}

sub _handle_single_tag_end {
    my $self = shift;
    my $stack = $self->[3][0];
    my $depth = 1;
    my $index;
    for (my $i = 2 ; $i < @$stack ; $i++) {
        my $type = $stack->[$i][0];
        if ($type eq 'TagOpenOpen') {
            $depth++;
        } elsif ($type eq 'TagCloseOpen') {
            $depth--;
            if ($depth == 0) { $index = $i; last }
        } elsif ($type eq 'TagCloseSelfclose') {
            $depth--;
            if ($depth == 0) {
                die "_handle_single_tag_end() got an unexpected TagCloseSelfclose\n";
            }
        }
    }
    die "_handle_single_tag_end() missed a TagCloseOpen\n" unless defined $index;
    my $padding = $stack->[$index][2];
    $stack->[$index] = [ 'TagCloseSelfclose', $padding, 1 ];
    return $self->_pop;
}

sub _really_parse_tag {
    my $self = shift;
    my $data = _new_tag_data();
    $self->_push($CTX_TAG_OPEN);
    $self->_emit([ 'TagOpenOpen' ]);
    while (1) {
        my $this = $self->_read();
        my $nxt  = $self->_read(1);
        my $can_exit = !($data->{context} & ($CX_QUOTED | $CX_NAME))
            || ($data->{context} & $CX_NOTE_SPACE);

        if (ref $this) {
            if ($self->[3][1] & $CTX_TAG_ATTR) {
                if ($data->{context} & $CX_QUOTED) {
                    # Unclosed attribute quote: reset, don't die
                    $data->{context} = $CX_ATTR_VALUE;
                    $self->_memoize_bad_route;
                    $self->_pop;
                    $self->[1] = $data->{reset};
                    next;
                }
                $self->_pop;
            }
            $self->_fail_route;
        } elsif ($this eq '>' && $can_exit) {
            $self->_handle_tag_close_open($data, 'TagCloseOpen');
            $self->[3][1] = $CTX_TAG_BODY;
            my $name = $self->[3][0]->[1][1];
            return $self->_handle_single_only_tag_end() if is_single_only($name);
            return $self->_parse(0, 0) if is_parsable($name);
            return $self->_handle_blacklisted_tag();
        } elsif ($this eq '/' && !ref($nxt) && $nxt eq '>' && $can_exit) {
            $self->_handle_tag_close_open($data, 'TagCloseSelfclose');
            return $self->_pop;
        } else {
            $self->_handle_tag_data($data, $this);
        }
        $self->[1]++;
    }
}

sub _handle_invalid_tag_start {
    my $self = shift;
    my $reset = $self->[1] + 1;
    $self->[1] += 2;
    my $tag;
    my $ok = eval {
        my $this = $self->_read();
        die Text::MediaWiki::Parser::Tokenizer::BadRoute->new(0) if ref $this;
        my ($first) = split $TAG_SPLITTER, $this;
        die Text::MediaWiki::Parser::Tokenizer::BadRoute->new(0)
            unless is_single_only($first // '');
        $tag = $self->_really_parse_tag();
        1;
    };
    if ($ok) {
        $tag->[0][2] = 1;    # Flag the TagOpenOpen token
        $self->_emit_all($tag);
    } else {
        $self->[1] = $reset;
        push @{ $self->[3][2] }, '</';
    }
    return;
}

sub _parse_tag {
    my $self = shift;
    my $reset = $self->[1];
    $self->[1]++;
    my $tag;
    my $ok = eval { $tag = $self->_really_parse_tag(); 1 };
    if ($ok) {
        $self->_emit_all($tag);
    } else {
        $self->[1] = $reset;
        push @{ $self->[3][2] }, '<';
    }
    return;
}

sub _emit_style_tag {
    my ($self, $tag, $markup, $body) = @_;
    $self->_emit([ 'TagOpenOpen', $markup ]);
    push @{ $self->[3][2] }, $tag;
    $self->_emit([ 'TagCloseOpen' ]);
    $self->_emit_all($body);
    $self->_emit([ 'TagOpenClose' ]);
    push @{ $self->[3][2] }, $tag;
    $self->_emit([ 'TagCloseClose' ]);
    return;
}

sub _parse_italics {
    my $self = shift;
    my $reset = $self->[1];
    my $stack;
    my $ok = eval { $stack = $self->_parse($CTX_STYLE_ITALICS, 1); 1 };
    unless ($ok) {
        my $err = $@;
        $self->[1] = $reset;
        if (ref($err) && ($err->{context} & $CTX_STYLE_PASS_AGAIN)) {
            my $new_ctx = $CTX_STYLE_ITALICS | $CTX_STYLE_SECOND_PASS;
            my $ok2 = eval { $stack = $self->_parse($new_ctx, 1); 1 };
            unless ($ok2) {
                $self->[1] = $reset;
                push @{ $self->[3][2] }, "''";
                return;
            }
        } else {
            push @{ $self->[3][2] }, "''";
            return;
        }
    }
    $self->_emit_style_tag('i', "''", $stack);
    return;
}

sub _parse_bold {
    my $self = shift;
    my $reset = $self->[1];
    my $stack;
    my $ok = eval { $stack = $self->_parse($CTX_STYLE_BOLD, 1); 1 };
    unless ($ok) {
        $self->[1] = $reset;
        if ($self->[3][1] & $CTX_STYLE_SECOND_PASS) {
            push @{ $self->[3][2] }, "'";
            return 1;
        }
        if ($self->[3][1] & $CTX_STYLE_ITALICS) {
            $self->[3][1] |= $CTX_STYLE_PASS_AGAIN;
            push @{ $self->[3][2] }, "'''";
        } else {
            push @{ $self->[3][2] }, "'";
            $self->_parse_italics();
        }
        return 0;
    }
    $self->_emit_style_tag('b', "'''", $stack);
    return 0;
}

sub _parse_italics_and_bold {
    my $self = shift;
    my $reset = $self->[1];
    my $stack;
    my $ok = eval { $stack = $self->_parse($CTX_STYLE_BOLD, 1); 1 };

    if ($ok) {
        $reset = $self->[1];
        my $stack2;
        my $ok2 = eval { $stack2 = $self->_parse($CTX_STYLE_ITALICS, 1); 1 };
        if ($ok2) {
            $self->_push(0);
            $self->_emit_style_tag('b', "'''", $stack);
            $self->_emit_all($stack2);
            $self->_emit_style_tag('i', "''", $self->_pop);
        } else {
            $self->[1] = $reset;
            push @{ $self->[3][2] }, "''";
            $self->_emit_style_tag('b', "'''", $stack);
        }
        return;
    }

    $self->[1] = $reset;
    my $ok3 = eval { $stack = $self->_parse($CTX_STYLE_ITALICS, 1); 1 };
    unless ($ok3) {
        $self->[1] = $reset;
        push @{ $self->[3][2] }, "'''''";
        return;
    }
    $reset = $self->[1];
    my $stack2;
    my $ok4 = eval { $stack2 = $self->_parse($CTX_STYLE_BOLD, 1); 1 };
    if ($ok4) {
        $self->_push(0);
        $self->_emit_style_tag('i', "''", $stack);
        $self->_emit_all($stack2);
        $self->_emit_style_tag('b', "'''", $self->_pop);
    } else {
        $self->[1] = $reset;
        push @{ $self->[3][2] }, "'''";
        $self->_emit_style_tag('i', "''", $stack);
    }
    return;
}

sub _parse_style {
    my $self = shift;
    $self->[1] += 2;
    my $ticks = 2;
    while ($self->_read() eq "'") {
        $self->[1]++;
        $ticks++;
    }
    my $italics = $self->[3][1] & $CTX_STYLE_ITALICS;
    my $bold    = $self->[3][1] & $CTX_STYLE_BOLD;

    if ($ticks > 5) {
        push @{ $self->[3][2] }, "'" x ($ticks - 5);
        $ticks = 5;
    } elsif ($ticks == 4) {
        push @{ $self->[3][2] }, "'";
        $ticks = 3;
    }

    if (($italics && ($ticks == 2 || $ticks == 5))
        || ($bold && ($ticks == 3 || $ticks == 5))) {
        if ($ticks == 5) {
            $self->[1] -= $italics ? 3 : 2;
        }
        return $self->_pop;
    }
    if ($self->[5] >= $MAX_DEPTH) {
        if ($ticks == 3) {
            if ($self->[3][1] & $CTX_STYLE_SECOND_PASS) {
                push @{ $self->[3][2] }, "'";
                return $self->_pop;
            }
            if ($self->[3][1] & $CTX_STYLE_ITALICS) {
                $self->[3][1] |= $CTX_STYLE_PASS_AGAIN;
            }
        }
        push @{ $self->[3][2] }, "'" x $ticks;
    } elsif ($ticks == 2) {
        $self->_parse_italics();
    } elsif ($ticks == 3) {
        if ($self->_parse_bold()) {
            return $self->_pop;
        }
    } else {    # ticks == 5
        $self->_parse_italics_and_bold();
    }
    $self->[1]--;
    return;
}

sub _handle_list_marker {
    my $self = shift;
    my $markup = $self->_read();
    $self->[3][1] |= $CTX_DL_TERM if $markup eq ';';
    $self->_emit([ 'TagOpenOpen', $markup ]);
    push @{ $self->[3][2] }, get_html_tag($markup);
    $self->_emit([ 'TagCloseSelfclose' ]);
    return;
}

sub _handle_list {
    my $self = shift;
    $self->_handle_list_marker();
    while (1) {
        my $nxt = $self->_read(1);
        last if ref($nxt);
        last unless $nxt eq '#' || $nxt eq '*' || $nxt eq ';' || $nxt eq ':';
        $self->[1]++;
        $self->_handle_list_marker();
    }
    return;
}

sub _handle_hr {
    my $self = shift;
    my $length = 4;
    $self->[1] += 3;
    while ($self->_read(1) eq '-') {
        $length++;
        $self->[1]++;
    }
    $self->_emit([ 'TagOpenOpen', '-' x $length ]);
    push @{ $self->[3][2] }, 'hr';
    $self->_emit([ 'TagCloseSelfclose' ]);
    return;
}

sub _handle_dl_term {
    my $self = shift;
    $self->[3][1] ^= $CTX_DL_TERM;
    if ($self->_read() eq ':') {
        $self->_handle_list_marker();
    } else {
        push @{ $self->[3][2] }, "\n";
    }
    return;
}

sub _emit_table_tag {
    my ($self, $open_open_markup, $tag, $style, $padding,
        $close_open_markup, $contents, $open_close_markup) = @_;
    $self->_emit([ 'TagOpenOpen', $open_open_markup ]);
    push @{ $self->[3][2] }, $tag;
    $self->_emit_all($style) if $style && @$style;
    if ($close_open_markup) {
        $self->_emit([ 'TagCloseOpen', $close_open_markup, $padding ]);
    } else {
        $self->_emit([ 'TagCloseOpen', undef, $padding ]);
    }
    $self->_emit_all($contents) if $contents && @$contents;
    $self->_emit([ 'TagOpenClose', $open_close_markup ]);
    push @{ $self->[3][2] }, $tag;
    $self->_emit([ 'TagCloseClose' ]);
    return;
}

sub _handle_table_style {
    my ($self, $end_token) = @_;
    my $data = _new_tag_data();
    $data->{context} = $CX_ATTR_READY;
    while (1) {
        my $this = $self->_read();
        my $can_exit = !($data->{context} & $CX_QUOTED)
            || ($data->{context} & $CX_NOTE_SPACE);

        if (!ref($this) && $this eq $end_token && $can_exit) {
            if ($data->{context} & ($CX_ATTR_NAME | $CX_ATTR_VALUE)) {
                $self->_push_tag_buffer($data);
            }
            $data->{padding}{first} .= $this if $this =~ /\A\s+\z/;
            return $data->{padding}{first};
        }
        if (ref($this) || $this eq $end_token) {
            if ($self->[3][1] & $CTX_TAG_ATTR) {
                if ($data->{context} & $CX_QUOTED) {
                    # Unclosed attribute quote: reset, don't die
                    $data->{context} = $CX_ATTR_VALUE;
                    $self->_memoize_bad_route;
                    $self->_pop;
                    $self->[1] = $data->{reset};
                    next;
                }
                $self->_pop;
            }
            $self->_fail_route;
        }
        $self->_handle_tag_data($data, $this);
        $self->[1]++;
    }
}

sub _parse_table {
    my $self = shift;
    my $reset = $self->[1];
    $self->[1] += 2;
    my $padding;
    my $ok = eval {
        $self->_push($CTX_TABLE_OPEN);
        $padding = $self->_handle_table_style("\n");
        1;
    };
    unless ($ok) {
        $self->[1] = $reset;
        push @{ $self->[3][2] }, '{';
        return;
    }
    my $style = $self->_pop;

    $self->[1]++;
    my $restore_point = $self->[3][3];
    my $table;
    my $ok2 = eval { $table = $self->_parse($CTX_TABLE_OPEN, 1); 1 };
    unless ($ok2) {
        while ($self->[3][3] ne $restore_point) {
            $self->_memoize_bad_route;
            $self->_pop;
        }
        $self->[1] = $reset;
        push @{ $self->[3][2] }, '{';
        return;
    }

    $self->_emit_table_tag('{|', 'table', $style, $padding, undef, $table, '|}');
    $self->[1]--;    # Offset displacement done by _parse()
    return;
}

sub _handle_table_row {
    my $self = shift;
    $self->[1] += 2;
    if ($self->[5] >= $MAX_DEPTH) {
        push @{ $self->[3][2] }, '|-';
        $self->[1]--;
        return;
    }

    $self->_push($CTX_TABLE_OPEN | $CTX_TABLE_ROW_OPEN);
    my $padding = $self->_handle_table_style("\n");
    my $style = $self->_pop;

    $self->[1]++;    # Don't parse the style separator
    my $row = $self->_parse($CTX_TABLE_OPEN | $CTX_TABLE_ROW_OPEN, 1);

    $self->_emit_table_tag('|-', 'tr', $style, $padding, undef, $row, '');
    $self->[1]--;    # Offset displacement done by _parse()
    return;
}

sub _handle_table_cell {
    my ($self, $markup, $tag, $line_context) = @_;
    my $old_context = $self->[3][1];
    my ($padding, $style) = ('', undef);
    $self->[1] += length $markup;
    my $reset = $self->[1];

    if ($self->[5] >= $MAX_DEPTH) {
        push @{ $self->[3][2] }, $markup;
        $self->[1]--;
        return;
    }

    my $cell = $self->_parse(
        $CTX_TABLE_OPEN
            | $CTX_TABLE_CELL_OPEN
            | $line_context
            | $CTX_TABLE_CELL_STYLE,
        1
    );
    my $cell_context = $self->[3][1];
    $self->[3][1] = $old_context;
    my $reset_for_style = $cell_context & $CTX_TABLE_CELL_STYLE;

    if ($reset_for_style) {
        $self->[1] = $reset;
        $self->_push($CTX_TABLE_OPEN | $CTX_TABLE_CELL_OPEN | $line_context);
        $padding = $self->_handle_table_style('|');
        $style = $self->_pop;
        $self->[1]++;    # Don't parse the style separator
        $cell = $self->_parse(
            $CTX_TABLE_OPEN | $CTX_TABLE_CELL_OPEN | $line_context, 1);
        $cell_context = $self->[3][1];
        $self->[3][1] = $old_context;
    }

    my $close_open_markup = $reset_for_style ? '|' : undef;
    $self->_emit_table_tag($markup, $tag, $style, $padding,
        $close_open_markup, $cell, '');
    # Keep header/cell line contexts:
    $self->[3][1] |= $cell_context & ($CTX_TABLE_TH_LINE | $CTX_TABLE_TD_LINE);
    $self->[1]--;    # Offset displacement done by _parse()
    return;
}

sub _handle_table_cell_end {
    my ($self, $reset_for_style) = @_;
    if ($reset_for_style) {
        $self->[3][1] |= $CTX_TABLE_CELL_STYLE;
    } else {
        $self->[3][1] &= ~$CTX_TABLE_CELL_STYLE;
    }
    return $self->_pop(1);
}

sub _handle_table_row_end {
    my $self = shift;
    return $self->_pop;
}

sub _handle_table_end {
    my $self = shift;
    $self->[1] += 2;
    return $self->_pop;
}

sub _handle_end {
    my $self = shift;
    if ($self->[3][1] & $CTX_FAIL) {
        if ($self->[3][1] & $CTX_TAG_BODY) {
            if (is_single($self->[3][0]->[1][1])) {
                return $self->_handle_single_tag_end();
            }
        }
        if ($self->[3][1] & $CTX_TABLE_CELL_OPEN) {
            $self->_pop;
        }
        if ($self->[3][1] & $CTX_DOUBLE) {
            $self->_pop;
        }
        $self->_fail_route;
    }
    return $self->_pop;
}

sub _verify_safe {
    my ($self, $this) = @_;
    my $context = $self->[3][1];
    return 0 if $context & $CTX_FAIL_NEXT;

    if ($context & $CTX_WIKILINK_TITLE) {
        if ((!ref($this) && $this eq ']') || (!ref($this) && $this eq '{')) {
            $self->[3][1] |= $CTX_FAIL_NEXT;
        } elsif (!ref($this) && ($this eq "\n" || $this eq '['
            || $this eq '}' || $this eq '>')) {
            return 0;
        } elsif (!ref($this) && $this eq '<') {
            if ($self->_read(1) eq '!') {
                $self->[3][1] |= $CTX_FAIL_NEXT;
            } else {
                return 0;
            }
        }
        return 1;
    }

    if ($context & $CTX_EXT_LINK_TITLE) {
        return (!ref($this) && $this eq "\n") ? 0 : 1;
    }

    if ($context & $CTX_TEMPLATE_NAME) {
        if (!ref($this) && $this eq '{') {
            $self->[3][1] |= $CTX_HAS_TEMPLATE | $CTX_FAIL_NEXT;
            return 1;
        }
        if ((!ref($this) && $this eq '}')
            || (!ref($this) && $this eq '<' && $self->_read(1) eq '!')) {
            $self->[3][1] |= $CTX_FAIL_NEXT;
            return 1;
        }
        if (!ref($this) && ($this eq '[' || $this eq ']'
            || $this eq '<' || $this eq '>')) {
            return 0;
        }
        if (!ref($this) && $this eq '|') {
            return 1;
        }
        if ($context & $CTX_HAS_TEXT) {
            if ($context & $CTX_FAIL_ON_TEXT) {
                return 0 if ref($this) || $this !~ /\A\s*\z/;
            } elsif (!ref($this) && $this eq "\n") {
                $self->[3][1] |= $CTX_FAIL_ON_TEXT;
            }
        } elsif (ref($this) || $this !~ /\A\s*\z/) {
            $self->[3][1] |= $CTX_HAS_TEXT;
        }
        return 1;
    }

    if ($context & $CTX_TAG_CLOSE) {
        return (!ref($this) && $this eq '<') ? 0 : 1;
    }

    if ($context & $CTX_FAIL_ON_EQUALS) {
        return 0 if !ref($this) && $this eq '=';
    } elsif ($context & $CTX_FAIL_ON_LBRACE) {
        if ((!ref($this) && $this eq '{')
            || ($self->_read(-1) eq '{' && $self->_read(-2) eq '{')) {
            if ($context & $CTX_TEMPLATE) {
                $self->[3][1] |= $CTX_FAIL_ON_EQUALS;
            } else {
                $self->[3][1] |= $CTX_FAIL_NEXT;
            }
            return 1;
        }
        $self->[3][1] ^= $CTX_FAIL_ON_LBRACE;
    } elsif ($context & $CTX_FAIL_ON_RBRACE) {
        if (!ref($this) && $this eq '}') {
            $self->[3][1] |= $CTX_FAIL_NEXT;
            return 1;
        }
        $self->[3][1] ^= $CTX_FAIL_ON_RBRACE;
    } elsif (!ref($this) && $this eq '{') {
        $self->[3][1] |= $CTX_FAIL_ON_LBRACE;
    } elsif (!ref($this) && $this eq '}') {
        $self->[3][1] |= $CTX_FAIL_ON_RBRACE;
    }
    return 1;
}

sub _at_line_start {
    my $self = shift;
    my $prev = $self->_read(-1);
    return 1 if ref($prev) || $prev eq "\n";
    my $prev2 = $self->_read(-2);
    return 1 if (ref($prev2) || $prev2 eq "\n") && $prev =~ /\A\s+\z/;
    return 0;
}

sub _parse {
    my ($self, $context, $push) = @_;
    $context = 0 unless defined $context;
    $push = 1 unless defined $push;
    $self->_push($context) if $push;

    my $text = $self->[0];
    my $len  = @$text;
    while (1) {
        my $head = $self->[1];
        my $this = $head >= 0 && $head < $len ? $text->[$head] : $self->_read();
        my $ctx  = $self->[3][1];
        if ($ctx & $CTX_UNSAFE) {
            unless ($self->_verify_safe($this)) {
                $self->_pop if $ctx & $CTX_DOUBLE;
                $self->_fail_route;
            }
            $ctx = $self->[3][1];
        }

        return $self->_handle_end() if ref $this;
        if (length($this) != 1 || !$MARKERS{$this}) {
            push @{ $self->[3][2] }, $this;
            $self->[1] = $head + 1;
            next;
        }

        my $nxt = $head + 1 < $len ? $text->[$head + 1] : $self->_read(1);
        my $prev = $head > 0 ? $text->[$head - 1] : ($head == 0 ? $START : $self->_read(-1));

        if ($this eq '{' && !ref($nxt) && $nxt eq '{') {
            if ($self->[5] < $MAX_DEPTH) {
                $self->_parse_template_or_argument();
            } else {
                push @{ $self->[3][2] }, '{';
            }
        } elsif ($this eq '|' && ($ctx & $CTX_TEMPLATE)) {
            $self->_handle_template_param();
        } elsif ($this eq '=' && ($ctx & $CTX_TEMPLATE_PARAM_KEY)) {
            if (!($self->[4] & $CTX_GL_HEADING)
                && (ref($prev) || $prev eq "\n")
                && !ref($nxt) && $nxt eq '=') {
                $self->_parse_heading();
            } else {
                $self->_handle_template_param_value();
            }
        } elsif ($this eq '}' && !ref($nxt) && $nxt eq '}'
            && ($ctx & $CTX_TEMPLATE)) {
            return $self->_handle_template_end();
        } elsif ($this eq '|' && ($ctx & $CTX_ARGUMENT_NAME)) {
            $self->_handle_argument_separator();
        } elsif ($this eq '}' && !ref($nxt) && $nxt eq '}'
            && ($ctx & $CTX_ARGUMENT)) {
            if ($self->_read(2) eq '}') {
                return $self->_handle_argument_end();
            }
            push @{ $self->[3][2] }, '}';
        } elsif ($this eq '[' && !ref($nxt) && $nxt eq '[' && $self->[5] < $MAX_DEPTH) {
            if (!($ctx & $CTX_NO_WIKILINKS)) {
                $self->_parse_wikilink();
            } else {
                push @{ $self->[3][2] }, '[';
            }
        } elsif ($this eq '|' && ($ctx & $CTX_WIKILINK_TITLE)) {
            $self->_handle_wikilink_separator();
        } elsif ($this eq ']' && !ref($nxt) && $nxt eq ']'
            && ($ctx & $CTX_WIKILINK)) {
            return $self->_handle_wikilink_end();
        } elsif ($this eq '[') {
            $self->_parse_external_link(1);
        } elsif ($this eq ':' && !ref($prev) && !$MARKERS{$prev}) {
            $self->_parse_external_link(0);
        } elsif ($this eq ']' && ($ctx & $CTX_EXT_LINK_TITLE)) {
            return $self->_pop;
        } elsif ($this eq '=' && !($self->[4] & $CTX_GL_HEADING)
            && !($ctx & $CTX_TEMPLATE)) {
            if (ref($prev) || $prev eq "\n") {
                $self->_parse_heading();
            } else {
                push @{ $self->[3][2] }, '=';
            }
        } elsif ($this eq '=' && ($ctx & $CTX_HEADING)) {
            return $self->_handle_heading_end();
        } elsif ($this eq "\n" && ($ctx & $CTX_HEADING)) {
            $self->_fail_route;
        } elsif ($this eq '&') {
            $self->_parse_entity();
        } elsif ($this eq '<' && !ref($nxt) && $nxt eq '!') {
            if ($self->_read(2) eq '-' && $self->_read(3) eq '-') {
                $self->_parse_comment();
            } else {
                push @{ $self->[3][2] }, $this;
            }
        } elsif ($this eq '<' && !ref($nxt) && $nxt eq '/'
            && !ref($self->_read(2))) {
            if ($ctx & $CTX_TAG_BODY) {
                $self->_handle_tag_open_close();
            } else {
                $self->_handle_invalid_tag_start();
            }
        } elsif ($this eq '<' && !($ctx & $CTX_TAG_CLOSE)) {
            if ($self->[5] < $MAX_DEPTH) {
                $self->_parse_tag();
            } else {
                push @{ $self->[3][2] }, '<';
            }
        } elsif ($this eq '>' && ($ctx & $CTX_TAG_CLOSE)) {
            return $self->_handle_tag_close_close();
        } elsif ($this eq "'" && !ref($nxt) && $nxt eq "'"
            && !$self->[7]) {
            my $result = $self->_parse_style();
            return $result if defined $result;
        } elsif ((ref($prev) || $prev eq "\n")
            && ($this eq '#' || $this eq '*' || $this eq ';' || $this eq ':')) {
            $self->_handle_list();
        } elsif ((ref($prev) || $prev eq "\n")
            && $this eq '-' && !ref($nxt) && $nxt eq '-'
            && $self->_read(2) eq '-' && $self->_read(3) eq '-') {
            $self->_handle_hr();
        } elsif (($this eq "\n" || $this eq ':')
            && ($ctx & $CTX_DL_TERM)) {
            $self->_handle_dl_term();
            if ($this eq "\n") {
                # Kill potential table contexts
                $self->[3][1] &= ~$CTX_TABLE_CELL_LINE_CONTEXTS;
            }
        } elsif ($this eq '{' && !ref($nxt) && $nxt eq '|'
            && $self->_at_line_start()) {
            if ($self->[5] < $MAX_DEPTH) {
                $self->_parse_table();
            } else {
                push @{ $self->[3][2] }, '{';
            }
        } elsif ($ctx & $CTX_TABLE_OPEN) {
            if ($this eq '|' && !ref($nxt) && $nxt eq '|'
                && ($ctx & $CTX_TABLE_TD_LINE)) {
                if ($ctx & $CTX_TABLE_CELL_OPEN) {
                    return $self->_handle_table_cell_end();
                }
                $self->_handle_table_cell('||', 'td', $CTX_TABLE_TD_LINE);
            } elsif ($this eq '|' && !ref($nxt) && $nxt eq '|'
                && ($ctx & $CTX_TABLE_TH_LINE)) {
                if ($ctx & $CTX_TABLE_CELL_OPEN) {
                    return $self->_handle_table_cell_end();
                }
                $self->_handle_table_cell('||', 'th', $CTX_TABLE_TH_LINE);
            } elsif ($this eq '!' && !ref($nxt) && $nxt eq '!'
                && ($ctx & $CTX_TABLE_TH_LINE)) {
                if ($ctx & $CTX_TABLE_CELL_OPEN) {
                    return $self->_handle_table_cell_end();
                }
                $self->_handle_table_cell('!!', 'th', $CTX_TABLE_TH_LINE);
            } elsif ($this eq '|' && ($ctx & $CTX_TABLE_CELL_STYLE)) {
                return $self->_handle_table_cell_end(1);
            } elsif ($this eq "\n"
                && ($ctx & $CTX_TABLE_CELL_LINE_CONTEXTS)) {
                # On a newline, clear out cell line contexts
                $self->[3][1] &= ~$CTX_TABLE_CELL_LINE_CONTEXTS;
                push @{ $self->[3][2] }, $this;
            } elsif ($self->_at_line_start()) {
                if ($this eq '|' && !ref($nxt) && $nxt eq '}') {
                    if ($ctx & $CTX_TABLE_CELL_OPEN) {
                        return $self->_handle_table_cell_end();
                    }
                    if ($ctx & $CTX_TABLE_ROW_OPEN) {
                        return $self->_handle_table_row_end();
                    }
                    return $self->_handle_table_end();
                }
                if ($this eq '|' && !ref($nxt) && $nxt eq '-') {
                    if ($ctx & $CTX_TABLE_CELL_OPEN) {
                        return $self->_handle_table_cell_end();
                    }
                    if ($ctx & $CTX_TABLE_ROW_OPEN) {
                        return $self->_handle_table_row_end();
                    }
                    $self->_handle_table_row();
                } elsif ($this eq '|') {
                    if ($ctx & $CTX_TABLE_CELL_OPEN) {
                        return $self->_handle_table_cell_end();
                    }
                    $self->_handle_table_cell('|', 'td', $CTX_TABLE_TD_LINE);
                } elsif ($this eq '!') {
                    if ($ctx & $CTX_TABLE_CELL_OPEN) {
                        return $self->_handle_table_cell_end();
                    }
                    $self->_handle_table_cell('!', 'th', $CTX_TABLE_TH_LINE);
                } else {
                    push @{ $self->[3][2] }, $this;
                }
            } else {
                push @{ $self->[3][2] }, $this;
            }
        } else {
            push @{ $self->[3][2] }, $this;
        }
        $self->[1]++;
    }
}

sub tokenize {
    my ($self, $text, $context, $skip_style_tags) = @_;
    $context = 0 unless defined $context;

    my @segments = grep { length } split $SPLIT_RE, $text;
    $self->[0]       = \@segments;
    $self->[1]       = 0;
    $self->[4]     = 0;
    $self->[5]      = 0;
    $self->[6] = {};
    $self->[3] = undef;
    $self->[7] = $skip_style_tags ? 1 : 0;

    my $result;
    my $ok = eval { $result = $self->_parse($context, 1); 1 };
    unless ($ok) {
        my $err = $@;
        die "tokenizer exited with BadRoute: " . (ref($err) ? 'BadRoute' : $err);
    }
    die "tokenizer exited with non-empty token stack\n" if @{ $self->[2] };
    return $result;
}

1;

__END__

=head1 NAME

Text::MediaWiki::Parser::Tokenizer - Split wikicode into tokens

=head1 SYNOPSIS

    use Text::MediaWiki::Parser::Tokenizer;

    my $tokens = Text::MediaWiki::Parser::Tokenizer->new->tokenize($wikitext);

=head1 DESCRIPTION

Turns a string of MediaWiki wikicode into a flat list of tokens, which
L<Text::MediaWiki::Parser::Builder> then assembles into a node tree.

This is a transliteration of the pure-Python tokenizer of mwparserfromhell,
including its backtracking: a route that fails is recorded (C<_bad_routes>)
and rejected on the next attempt, so ambiguous markup like
C<< {{a|''b''}} >> resolves exactly as it does in the original.

=head2 Methods

=over 4

=item B<new>

Creates a tokenizer. A tokenizer is reused between calls to C<tokenize>;
instances must not be shared between threads.

=item B<tokenize>(I<$text>, I<$context>, I<$skip_style_tags>)

Returns an array reference of tokens. I<$text> must be a decoded character
string. When I<$skip_style_tags> is true, C<''> and C<'''> are treated as
ordinary text, which sidesteps the classic crossed-markup problem.

=back

=head1 LICENSE

MIT. Ported from mwparserfromhell, copyright (C) 2012-2025 Ben Kurtovic.

=cut
