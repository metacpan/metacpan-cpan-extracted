package Test2::Tools::FastCheck::Arbitrary::Date;

use v5.36;

# Ported from src/arbitrary/date.ts
#
# Produces Time::Piece instances (UTC). They have a resolution of one second, and
# there is nothing like the "Invalid Date" of JavaScript.

use Exporter 'import';
use Scalar::Util qw(blessed);
use Test2::Tools::FastCheck::Arbitrary::Integer qw(integer);
use Test2::Tools::FastCheck::Util qw(assert_unmappable fail is_integer parse_options);
use Time::Piece ();

our @EXPORT_OK = qw(date);

use constant {
    DEFAULT_MIN => -62135596800,    # 0001-01-01T00:00:00Z
    DEFAULT_MAX => 253402300799,    # 9999-12-31T23:59:59Z
};

sub _to_epoch ($label, $bound) {
    my $epoch = blessed($bound) && $bound->can('epoch') ? $bound->epoch : $bound;
    fail(
        "fc->date $label must be a number of seconds since the epoch, or an object having a method epoch"
    ) if ref $epoch || $epoch !~ /\A-?[0-9]+\z/;

    return $epoch + 0;
}

sub date (@args) {
    my $c   = parse_options('fc->date', [ qw(min max) ], \@args);
    my $min = defined $c->{min} ? _to_epoch('min', $c->{min}) : DEFAULT_MIN;
    my $max = defined $c->{max} ? _to_epoch('max', $c->{max}) : DEFAULT_MAX;
    fail('fc->date max must be greater or equal to min') if $min > $max;

    return integer(min => $min, max => $max)->map(
        sub ($epoch) { scalar Time::Piece::gmtime($epoch) },
        sub ($date) {
            assert_unmappable(blessed($date) && $date->isa('Time::Piece'));
            $date->epoch;
        },
    );
}

1;
