use strict;
use warnings;
use Test::More;
use Music::Scales qw(is_scale);

my @valid = qw(
    major maj minor min m
    pentatonicmajor pmajor pmaj
    pentatonicminor pmin pminor
    dor io bl hm mm
    Major MAJOR
);
push @valid, 'harmonic minor', 'melodic-minor', '3 semitone';

my @invalid = ('x', 'foo', '', 'majorx', 'zzz');

plan tests => @valid + @invalid + 1;

ok(is_scale($_), "valid: $_")    for @valid;
ok(!is_scale($_), "invalid: '$_'") for @invalid;
is(is_scale(undef), 0, 'undef is not a scale');