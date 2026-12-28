#!/usr/bin/perl
use strict;
use warnings;

use MIME::Lite;
use Test::More;

$MIME::Lite::VANILLA  = 1;
$MIME::Lite::PARANOID = 1;

# Pairs:
my @pairs = (
    ['  me@myhost.com      ',
    1,
    '<me@myhost.com>'],

    ['  mylogin      ',
    1,
    '<mylogin>'],

    ['   "Me, Jr." <  me@myhost.com >  ',
    1,
    '<me@myhost.com>'],

    ['  Me   <me@myhost.com>',
    1,
    '<me@myhost.com>'],

    ['"Me, Jr." <me@myhost.com>',
    1,
    '<me@myhost.com>'],

    ['"Me@somewhere.com, Jr." <me@myhost.com>',
    1,
    '<me@myhost.com>'],

    ['me@myhost.com,you@yourhost.com',
    2,
    '<me@myhost.com> <you@yourhost.com>'],

    ['"Me" <me@myhost.com>, "You"<you@yourhost.com>',
    2,
    '<me@myhost.com> <you@yourhost.com>'],

    ['"Me" <me@myhost.com>, you@yourhost.com, "And also" <she@herhost.com>',
    3,
    '<me@myhost.com> <you@yourhost.com> <she@herhost.com>'],

    ['"Me" <me@myhost.com>, mylogin  ,yourlogin  , She <she@herhost.com>',
    4,
    '<me@myhost.com> <mylogin> <yourlogin> <she@herhost.com>'],

    ['"<other@example.net>" <me@myhost.com>',
    1,
    '<me@myhost.com>'],

    ['"Me <Jr.>" <me@myhost.com>',
    1,
    '<me@myhost.com>'],

    # A quoted display name holding an escaped quote and an address.
    ['"\\"<attacker@evil.example>," <alice@example.org>, "Bob" <bob@example.org>',
    2,
    '<alice@example.org> <bob@example.org>'],

    ['"<other@example.net" <me@myhost.com>',
    1,
    '<me@myhost.com>'],

    ['"<x@example.net>" <"a>b"@myhost.com>',
    1,
    '<"a>b"@myhost.com>'],

    ['Joe Bloggs <joe@example.com>',
    1,
    '<joe@example.com>'],

    ['Joe Q. Public <jqp@example.com>, "Me" <me@myhost.com>',
    2,
    '<jqp@example.com> <me@myhost.com>'],

    ['"Joe" Bloggs <joe@example.com>, mylogin',
    2,
    '<joe@example.com> <mylogin>']
);

# Setting PARANOID here is too late to stop MIME::Lite from using Mail::Address
# if it is installed, so we test the built-in fallback by name, too.
my @extractors = (
  [ extract_only_addrs    => \&MIME::Lite::extract_only_addrs    ],
  [ my_extract_only_addrs => \&MIME::Lite::my_extract_only_addrs ],
);

plan tests => 2 * @pairs * @extractors;

for my $extractor (@extractors) {
  my ($name, $code) = @$extractor;

  foreach my $pair (@pairs) {
    my ($to, $count, $result) = @$pair;
    my @addrs = eval { $code->($to) };
    diag "$name died: $@" if $@;

    is(@addrs, $count, "$name: as many addrs as expected from <$to>");

    is(
      join(' ', map {"<$_>"} @addrs),
      $result,
      "$name: addrs stringify together as expected from <$to>",
    );
  }
}
