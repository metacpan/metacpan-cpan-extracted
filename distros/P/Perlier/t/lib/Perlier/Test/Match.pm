package Perlier::Test::Match;
use v5.26;
use warnings;

# A keyword of a source filter, as CPAN's match/case: perl reads it, the
# grammar does not, and formatting breaks it
#   match ($x : eq) { case (1) { ... } default { ... } }
# For tests that need such code without the module.

use Filter::Util::Call qw(filter_add filter_read);

my $MATCH = qr{
  \bmatch \s* \( (\$\w+) \s* : \s* eq \) \s* \{
    \s* case \s* \( ([^()]*) \) \s* \{ ([^{}]*) \}
    \s* default \s* \{ ([^{}]*) \}
  \s* \}
}x;

sub import {
  filter_add(sub {
    my $status = filter_read();
    s/$MATCH/if ($1 eq $2) {$3} else {$4}/g if $status > 0;
    return $status;
  });
}

1;
