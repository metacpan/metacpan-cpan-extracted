#!/usr/bin/perl
use strict;
use warnings;

use MIME::Lite;
use Test::More;
use Time::HiRes ();

if (eval { require MIME::Types; MIME::Types->VERSION(1.28); 1 }) {
  plan tests => 2;
} else {
  plan skip_all => "MIME::Types >= 1.28 not available";
}

sub encoding_ok {
  my ($type, $expect) = @_;

  subtest "Type => $type" => sub {
    my $start = Time::HiRes::time();
    my $msg   = eval { MIME::Lite->new(Type => $type, Data => 'x') };
    my $took  = Time::HiRes::time() - $start;

    ok($msg, "built a message") or diag $@;
    is($msg && $msg->attr('content-transfer-encoding'), $expect, "got encoding $expect");
    cmp_ok($took, '<', 2, "and it was quick");
  };
}

encoding_ok('x(', 'base64');
encoding_ok('(.*.*.*.*)\d{9}', 'base64');
