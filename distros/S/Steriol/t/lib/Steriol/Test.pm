package Steriol::Test;

# Test helpers: a canonical, structure-revealing text form of Perl data.

use v5.36;
no warnings qw(experimental::builtin recursion);
use Exporter 'import';
use B ();
use Scalar::Util qw(blessed reftype refaddr isweak);

our @EXPORT_OK = qw(show hex2bin bin2hex read_hex_file);

# show($data): a string that differs whenever the data differ in a way
# Steriol keeps: numbers versus strings, the UTF-8 flag, booleans, classes,
# shared and cyclic structure, weak references, hash order when tied.
sub show ($data) {
    my %seen;
    my $n = 0;
    my $walk;
    $walk = sub ($v) {
        return 'undef' unless defined $v;
        if (!ref $v) {
            return $v ? 'true' : 'false' if builtin::is_bool($v);
            return 'v"' . sprintf('%vd', $v) . '"' if ref \$v eq 'VSTRING';
            if (builtin::created_as_number($v)) {
                my $f = B::svref_2object(\$v)->FLAGS;
                return ($f & B::SVf_IOK) ? "I$v" : 'N' . sprintf('%.17g', $v);
            }
            my $s = $v =~ s/([^\x20-\x7e])/sprintf('\\x{%x}', ord $1)/ger;
            return (utf8::is_utf8($v) ? 'U' : 'B') . qq("$s");
        }
        my $a = refaddr $v;
        return "<seen $seen{$a}>" if exists $seen{$a};
        $seen{$a} = ++$n;
        my $class = blessed $v;
        if (defined $class) {
            return "BigRat($v)"  if $v->isa('Math::BigRat');
            return "BigInt($v)"  if $v->isa('Math::BigInt');
            return "Exact($v)"   if $class eq 'Steriol::Exact';
            return 'Bytes(' . $walk->($v->bytes) . ')' if $class eq 'Steriol::Bytes';
            return 'Typed(' . $v->type . ', ' . $walk->($v->value) . ')' if $class eq 'Steriol::Typed';
            return 'Packed(' . $v->type . ', ' . join(',', map { $walk->($_) } $v->list) . ')'
                if $class eq 'Steriol::Packed';
            if ($class eq 'Steriol::State') {
                return 'State(' . join(', ', $v->name, $walk->($v->origin), $walk->($v->message_id),
                    $walk->($v->data)) . ')';
            }
            return "$class:qr($v)" if re::is_regexp($v);
        }
        my $type = reftype $v;
        my $out;
        if ($type eq 'ARRAY') {
            $out = '[' . join(', ', map { (isweak($v->[$_]) ? 'weak ' : '') . $walk->($v->[$_]) } 0 .. $#$v) . ']';
        }
        elsif ($type eq 'HASH') {
            my $t = tied %$v;
            my @k = ref $t && ref $t eq 'Steriol::Hash::Ordered' ? $t->keys_in_order : sort keys %$v;
            $out = ($t ? 'ordered' : '') . '{'
                . join(', ', map { $walk->($_) . ' => ' . (isweak($v->{$_}) ? 'weak ' : '') . $walk->($v->{$_}) } @k)
                . '}';
        }
        elsif ($type eq 'SCALAR' || $type eq 'REF' || $type eq 'VSTRING') {
            $out = '\\' . (isweak($$v) ? 'weak ' : '') . $walk->($$v);
        }
        else { $out = "<$type>" }
        return defined $class ? "$class=$out" : $out;
    };
    my $r = $walk->($data);
    undef $walk;
    return $r;
}

sub hex2bin ($hex) {
    $hex =~ s/#.*//g;
    $hex =~ s/\s+//g;
    die "not hex: $hex" if $hex =~ /[^0-9a-fA-F]/ || length($hex) % 2;
    return pack 'H*', $hex;
}

sub bin2hex ($bin) { unpack 'H*', $bin }

# A golden file: "# key: value" lines, then the document as hex.
sub read_hex_file ($path) {
    open my $fh, '<', $path or die "$path: $!";
    my (%meta, $hex);
    while (my $line = <$fh>) {
        if ($line =~ /\A#\s*(\w+):\s*(.*?)\s*\z/) { $meta{$1} = $2; next }
        $hex .= $line;
    }
    $meta{doc} = hex2bin($hex // '');
    return \%meta;
}

1;
