package Perlier::Test::Tight;
use v5.26;
use warnings;

# A source filter that reads layout: a sum without spaces, 2+3, is a
# product. The grammar reads the code as perl does without it, so
# formatting changes what it compiles to, and nothing else gives that away.
# For tests that need such code.

use Filter::Util::Call qw(filter_add filter_read);

sub import {
  filter_add(sub {
    my $status = filter_read();
    s/\b(\d+)\+(\d+)\b/$1*$2/g if $status > 0;
    return $status;
  });
}

1;
