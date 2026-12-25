package Test2::Tools::FastCheck::Arbitrary::Id;

use v5.36;

# Ported from src/arbitrary/{uuid,ulid}.ts,
# src/arbitrary/_internals/builders/PaddedNumberArbitraryBuilder.ts and
# src/arbitrary/_internals/mappers/{NumberToPaddedEight,PaddedEightsToUuid,VersionsApplierForUuid,UintToBase32String}.ts

use Exporter 'import';
use Test2::Tools::FastCheck::Arbitrary::Integer qw(integer);
use Test2::Tools::FastCheck::Arbitrary::Tuple qw(tuple);
use Test2::Tools::FastCheck::Util qw(assert_unmappable fail is_string parse_options);

our @EXPORT_OK = qw(uuid ulid);

sub _padded_number ($min, $max) {
    return integer(min => $min, max => $max)->map(
        sub ($n) { sprintf '%08x', $n },
        sub ($value) {
            assert_unmappable(is_string($value) && $value =~ /\A[0-9a-f]{8}\z/);
            hex $value;
        },
    );
}

sub uuid (@args) {
    my $c        = parse_options('fc->uuid', ['version'], \@args);
    my $version  = $c->{version} // [ 1 .. 8 ];
    my @versions = ref $version ? @$version : $version;
    my %found;

    for my $v (@versions) {
        fail("Version $v has been requested at least twice for fc->uuid") if $found{$v}++;
        fail("Version $v is not supported by fc->uuid") unless $v =~ /\A(?:[1-9]|1[0-5])\z/;
    }

    fail('Must provide at least one version for fc->uuid') unless @versions;

    my %mapping          = map { sprintf('%x', $_) => sprintf('%x', $versions[$_]) } 0 .. $#versions;
    my %reversed_mapping = reverse %mapping;
    my $padded           = _padded_number(0, 0xffffffff);

    my $second = _padded_number(0, 0x10000000 * @versions - 1)->map(
        sub ($value) { $mapping{ substr $value, 0, 1 } . substr $value, 1 },
        sub ($value) {
            assert_unmappable(is_string($value)
                && exists $reversed_mapping{ substr $value, 0, 1 });
            return $reversed_mapping{ substr $value, 0, 1 } . substr $value, 1;
        },
    );

    return tuple($padded, $second, _padded_number(0x80000000, 0xbfffffff), $padded)->map(
        sub ($t) {
            join '-', $t->[0], substr($t->[1], 4), substr($t->[1], 0, 4),
                 substr($t->[2], 0, 4), substr($t->[2], 4) . $t->[3];
        },
        sub ($value) {
            assert_unmappable(is_string($value)
                && $value =~
                /\A([0-9a-f]{8})-([0-9a-f]{4})-([0-9a-f]{4})-([0-9a-f]{4})-([0-9a-f]{4})([0-9a-f]{8})\z/
            );

            return [ $1, $3 . $2, $4 . $5, $6 ];
        },
    );
}

my @BASE32       = split //, '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
my %BASE32_INDEX = map { $BASE32[$_] => $_ } 0 .. $#BASE32;

sub _to_base32 ($n, $length) {
    my $s = '';

    for (1 .. $length) {
        $s   = $BASE32[ $n & 31 ] . $s;
        $n >>= 5;
    }

    return $s;
}

sub _from_base32 ($s) {
    my $n = 0;
    $n = ($n << 5) | $BASE32_INDEX{$_} for split //, $s;
    return $n;
}

sub ulid () {
    return tuple(
        integer(min => 0, max => 2 ** 48 - 1),
        integer(min => 0, max => 2 ** 40 - 1),
        integer(min => 0, max => 2 ** 40 - 1),
    )->map(
        sub ($parts) {
            _to_base32($parts->[0], 10)
                . _to_base32($parts->[1], 8)
                . _to_base32($parts->[2], 8);
        },
        sub ($value) {
            assert_unmappable(is_string($value) && $value =~ /\A[0-9A-HJKMNP-TV-Z]{26}\z/);

            return [
                map { _from_base32($_) } substr($value, 0, 10),
                    substr($value, 10, 8),
                    substr($value, 18)
            ];
        },
    );
}

1;
