package Praxo::Contract04::StrictJson;

use strict;
use warnings;
use Encode ();
use JSON::PP ();
use Scalar::Util qw(blessed);
use Praxo::Contract04::JsonNumber ();
use Praxo::Contract04::JsonParseError ();

our $VERSION = '0.21.0';
use constant MAX_BYTES => (1 << 20);
use constant MAX_DEPTH => 64;

sub parse_bytes {
    my ($bytes) = @_;
    _fail('CONFIG_JSON_INVALID', 'configuration input must be bytes or string')
        unless defined($bytes) && !ref($bytes);
    my $raw = '';
    if (Encode::is_utf8($bytes)) {
        eval { $raw = Encode::encode('UTF-8', $bytes, Encode::FB_CROAK); 1 }
            or _fail('CONFIG_JSON_INVALID_UTF8', 'configuration is not valid UTF-8');
    } else {
        $raw = $bytes;
    }
    _fail('CONFIG_JSON_TOO_LARGE', 'configuration exceeds the input limit')
        if length($raw) > MAX_BYTES;
    my $text;
    eval { $text = Encode::decode('UTF-8', $raw, Encode::FB_CROAK); 1 }
        or _fail('CONFIG_JSON_INVALID_UTF8', 'configuration is not valid UTF-8');
    my $self = bless { text => $text, len => length($text), pos => 0 }, __PACKAGE__;
    my $value = $self->parse_value(0);
    $self->skip_ws;
    _fail('CONFIG_JSON_TRAILING', 'trailing data after JSON value')
        if $self->{pos} < $self->{len};
    return $value;
}

sub load_document_bytes {
    my ($bytes) = @_;
    my $value = parse_bytes($bytes);
    _fail('CONFIG_JSON_NOT_OBJECT', 'configuration must be a JSON object')
        unless ref($value) eq 'HASH';
    return $value;
}

sub parse_text {
    my ($text) = @_;
    return parse_bytes($text);
}

sub load_document_file {
    my ($path) = @_;
    open(my $fh, '<:raw', $path) or _fail('CONFIG_JSON_INVALID', 'unable to read configuration file');
    my $data = '';
    read($fh, $data, MAX_BYTES + 1);
    close $fh;
    return load_document_bytes($data);
}

sub to_plain {
    my ($value) = @_;
    return undef unless defined $value;
    if (blessed($value) && $value->isa('Praxo::Contract04::JsonNumber')) {
        return $value->value;
    }
    if (ref($value) eq 'HASH') {
        return { map { $_ => to_plain($value->{$_}) } keys %$value };
    }
    if (ref($value) eq 'ARRAY') {
        return [ map { to_plain($_) } @$value ];
    }
    return $value;
}

sub is_int {
    my ($value) = @_;
    return 1 if blessed($value)
        && $value->isa('Praxo::Contract04::JsonNumber')
        && $value->kind eq 'int';
    return 0;
}

sub is_portable_int {
    my ($value, $min) = @_;
    $min = 0 unless defined $min;
    return 1 if blessed($value)
        && $value->isa('Praxo::Contract04::JsonNumber')
        && $value->is_portable_int($min);
    return 0;
}

sub _fail {
    my ($code, $message) = @_;
    die Praxo::Contract04::JsonParseError->new($code, $message);
}

sub _invalid {
    my ($self, $message) = @_;
    _fail('CONFIG_JSON_INVALID', $message // 'configuration is not valid JSON');
}

sub skip_ws {
    my ($self) = @_;
    my $len = $self->{len};
    my $pos = $self->{pos};
    my $text = $self->{text};
    $pos++ while $pos < $len && substr($text, $pos, 1) =~ /\A[ \t\n\r]\z/;
    $self->{pos} = $pos;
    return;
}

sub parse_value {
    my ($self, $depth) = @_;
    $self->skip_ws;
    _fail('CONFIG_JSON_TOO_DEEP', 'maximum nesting exceeded') if $depth > MAX_DEPTH;
    $self->_invalid('unexpected end of JSON input') if $self->{pos} >= $self->{len};
    my $ch = substr($self->{text}, $self->{pos}, 1);
    return $self->parse_object($depth + 1) if $ch eq '{';
    return $self->parse_array($depth + 1) if $ch eq '[';
    return $self->parse_string if $ch eq '"';
    if ($ch eq 't') {
        return $self->parse_literal('true', JSON::PP::true);
    }
    if ($ch eq 'f') {
        return $self->parse_literal('false', JSON::PP::false);
    }
    if ($ch eq 'n') {
        return $self->parse_literal('null', undef);
    }
    return $self->parse_number if $ch eq '-' || $ch =~ /\A[0-9]\z/;
    $self->_invalid;
}

sub parse_literal {
    my ($self, $word, $value) = @_;
    $self->_invalid unless substr($self->{text}, $self->{pos}, length($word)) eq $word;
    $self->{pos} += length($word);
    $self->_check_delimiter;
    return $value;
}

sub _check_delimiter {
    my ($self) = @_;
    return if $self->{pos} >= $self->{len};
    my $ch = substr($self->{text}, $self->{pos}, 1);
    $self->_invalid unless $ch =~ /\A[ \t\n\r,\]\}]\z/;
}

sub parse_object {
    my ($self, $depth) = @_;
    _fail('CONFIG_JSON_TOO_DEEP', 'maximum nesting exceeded') if $depth > MAX_DEPTH;
    $self->{pos}++;
    my %object;
    $self->skip_ws;
    if ($self->{pos} < $self->{len} && substr($self->{text}, $self->{pos}, 1) eq '}') {
        $self->{pos}++;
        return \%object;
    }
    while (1) {
        $self->skip_ws;
        $self->_invalid('object key must be a string')
            unless $self->{pos} < $self->{len} && substr($self->{text}, $self->{pos}, 1) eq '"';
        my $key = $self->parse_string;
        _fail('CONFIG_JSON_DUPLICATE_KEY', 'duplicate JSON object key') if exists $object{$key};
        $self->skip_ws;
        $self->_invalid unless $self->{pos} < $self->{len} && substr($self->{text}, $self->{pos}, 1) eq ':';
        $self->{pos}++;
        $object{$key} = $self->parse_value($depth);
        $self->skip_ws;
        $self->_invalid if $self->{pos} >= $self->{len};
        my $sep = substr($self->{text}, $self->{pos}, 1);
        $self->{pos}++;
        return \%object if $sep eq '}';
        $self->_invalid unless $sep eq ',';
    }
}

sub parse_array {
    my ($self, $depth) = @_;
    _fail('CONFIG_JSON_TOO_DEEP', 'maximum nesting exceeded') if $depth > MAX_DEPTH;
    $self->{pos}++;
    my @array;
    $self->skip_ws;
    if ($self->{pos} < $self->{len} && substr($self->{text}, $self->{pos}, 1) eq ']') {
        $self->{pos}++;
        return \@array;
    }
    while (1) {
        push @array, $self->parse_value($depth);
        $self->skip_ws;
        $self->_invalid if $self->{pos} >= $self->{len};
        my $sep = substr($self->{text}, $self->{pos}, 1);
        $self->{pos}++;
        return \@array if $sep eq ']';
        $self->_invalid unless $sep eq ',';
    }
}

sub parse_number {
    my ($self) = @_;
    pos($self->{text}) = $self->{pos};
    my $matched = ($self->{text} =~ /\G(-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?)/gc);
    $self->_invalid('invalid JSON number') unless $matched;
    my $raw = $1;
    $self->{pos} = pos($self->{text});
    $self->_check_delimiter;
    if ($raw =~ /[.eE]/) {
        my $num = 0 + $raw;
        my $rendered = lc("$num");
        $self->_invalid('non-finite numbers are not allowed') if $rendered =~ /inf|nan/;
        return Praxo::Contract04::JsonNumber->new('float', $raw, $num);
    }
    $self->_invalid('integer overflow') if length($raw) > 310;
    my $num = 0 + $raw;
    $self->_invalid('non-finite numbers are not allowed') if lc("$num") =~ /inf|nan/;
    return Praxo::Contract04::JsonNumber->new('int', $raw, $num);
}

sub parse_string {
    my ($self) = @_;
    $self->{pos}++;
    my $out = '';
    my $len = $self->{len};
    my $text = $self->{text};
    while ($self->{pos} < $len) {
        pos($text) = $self->{pos};
        $text =~ /\G([^"\\]*)/gc;
        my $chunk = $1;
        my $chunk_len = length($chunk);
        if ($chunk_len) {
            for my $cp (unpack('U*', $chunk)) {
                $self->_invalid('unescaped control character in string') if $cp < 0x20;
            }
            $out .= $chunk;
            $self->{pos} += $chunk_len;
        }
        $self->_invalid('unterminated string') if $self->{pos} >= $len;
        my $c = substr($text, $self->{pos}, 1);
        if ($c eq '"') {
            $self->{pos}++;
            return $out;
        }
        $self->_invalid unless $c eq '\\';
        $self->{pos}++;
        $self->_invalid('unterminated escape') if $self->{pos} >= $len;
        my $esc = substr($text, $self->{pos}, 1);
        $self->{pos}++;
        if ($esc eq '"') { $out .= '"'; next }
        if ($esc eq '\\') { $out .= '\\'; next }
        if ($esc eq '/') { $out .= '/'; next }
        if ($esc eq 'b') { $out .= "\b"; next }
        if ($esc eq 'f') { $out .= "\f"; next }
        if ($esc eq 'n') { $out .= "\n"; next }
        if ($esc eq 'r') { $out .= "\r"; next }
        if ($esc eq 't') { $out .= "\t"; next }
        if ($esc eq 'u') {
            my $code = $self->read_hex4;
            if ($code >= 0xD800 && $code <= 0xDBFF) {
                $self->_invalid('unpaired surrogate')
                    unless substr($text, $self->{pos}, 2) eq '\\u';
                $self->{pos} += 2;
                my $low = $self->read_hex4;
                $self->_invalid('unpaired surrogate') unless $low >= 0xDC00 && $low <= 0xDFFF;
                $code = 0x10000 + (($code - 0xD800) << 10) + ($low - 0xDC00);
            } elsif ($code >= 0xDC00 && $code <= 0xDFFF) {
                $self->_invalid('unpaired surrogate');
            }
            $out .= chr($code);
            next;
        }
        $self->_invalid('invalid escape sequence');
    }
    $self->_invalid('unterminated string');
}

sub read_hex4 {
    my ($self) = @_;
    $self->_invalid('invalid unicode escape') if $self->{pos} + 4 > $self->{len};
    my $hex = substr($self->{text}, $self->{pos}, 4);
    $self->_invalid('invalid unicode escape') unless $hex =~ /\A[0-9a-fA-F]{4}\z/;
    $self->{pos} += 4;
    return hex($hex);
}

1;

=head1 NAME

Praxo::Contract04::StrictJson - Bounded UTF-8 strict JSON parser rejecting duplicate keys

=head1 DESCRIPTION

Parses JSON bytes with duplicate-key rejection (including escaped keys), nesting
and byte bounds, strict UTF-8 and escape validation, and finite-number checks.

=cut
