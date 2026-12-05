package App::PPerlbrew::ReleaseJSON;
use strict;
use warnings;

# Decode-only adaptation of David Oswald's JSON::Tiny 0.58 (2012-2015),
# derived from Mojo::JSON. See LICENSES/JSON-Tiny for the Artistic License 2.0.
# MetaCPAN release records use ordinary numbers and boolean flags. The
# manager has no need for an encoder, arbitrary precision or blessed booleans.
my %escape = ('"' => '"', '\\' => '\\', '/' => '/', b => "\b", f => "\f",
              n => "\n", r => "\r", t => "\t");

sub decode {
    # All parser routines advance pos() on the same decoded string.
    local $_ = shift;
    die "Invalid UTF-8 in release metadata\n" unless utf8::decode($_);
    my $value = _value(0);
    /\G[ \t\r\n]*\z/gc or _error('Unexpected trailing data');
    return $value;
}

sub _value {
    my ($depth) = @_;
    _error('JSON nesting exceeds 64 levels') if $depth >= 64;
    /\G[ \t\r\n]*/gc;
    return _string() if /\G"/gc;
    return _object($depth + 1) if /\G\{/gc;
    return _array($depth + 1) if /\G\[/gc;
    return 0 + $1 if /\G(-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?)/gc;
    return 1 if /\Gtrue/gc;
    return 0 if /\Gfalse/gc;
    return undef if /\Gnull/gc;
    _error('Expected a JSON value');
}

sub _object {
    my ($depth) = @_;
    my %object;
    return \%object if /\G[ \t\r\n]*\}/gc;
    while (1) {
        /\G[ \t\r\n]*"/gc or _error('Expected an object key');
        my $key = _string();
        /\G[ \t\r\n]*:/gc or _error('Expected a colon');
        $object{$key} = _value($depth);
        last if /\G[ \t\r\n]*\}/gc;
        /\G[ \t\r\n]*,/gc or _error('Expected a comma or closing brace');
    }
    return \%object;
}

sub _array {
    my ($depth) = @_;
    my @items;
    return \@items if /\G[ \t\r\n]*\]/gc;
    while (1) {
        push @items, _value($depth);
        last if /\G[ \t\r\n]*\]/gc;
        /\G[ \t\r\n]*,/gc or _error('Expected a comma or closing bracket');
    }
    return \@items;
}

sub _string {
    my $text = '';
    while (1) {
        # Consume ordinary text in one pass, including long release notes.
        $text .= $1 if /\G([^"\\\x00-\x1f]+)/gc;
        return $text if /\G"/gc;
        if (m!\G\\(["\\/bfnrt])!gc) {
            $text .= $escape{$1};
            next;
        }
        /\G\\u([0-9a-fA-F]{4})/gc or _error('Invalid JSON string');
        my $code = hex $1;
        if ($code >= 0xd800 && $code <= 0xdbff) {
            /\G\\u([dD][c-fC-F][0-9a-fA-F]{2})/gc or _error('Missing low surrogate');
            $code = 0x10000 + ($code - 0xd800) * 0x400 + hex($1) - 0xdc00;
        } elsif ($code >= 0xdc00 && $code <= 0xdfff) {
            _error('Missing high surrogate');
        }
        $text .= chr $code;
    }
}

sub _error {
    die "$_[0] in release metadata at character " . (pos($_) || 0) . "\n";
}

1;
