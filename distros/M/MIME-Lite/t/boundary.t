#!/usr/bin/perl
use strict;
use warnings;

use MIME::Lite;
use Test::More;

sub boundary { MIME::Lite->new(Type => 'multipart/mixed')->attr('content-type.boundary') }

my @boundary = map { boundary() } 1 .. 2;

like($boundary[0], qr/\A_----------=_[0-9a-f]{32}\z/, "boundary is 128 random bits");
isnt($boundary[1], $boundary[0], "each message gets its own boundary");

{
  local $MIME::Lite::VANILLA = 1;
  like(boundary(), qr/\A_----------=_[0-9]+\z/, "VANILLA boundaries are a counter");
}

done_testing;
