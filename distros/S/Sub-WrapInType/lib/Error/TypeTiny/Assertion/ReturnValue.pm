package Error::TypeTiny::Assertion::ReturnValue;
use 5.010001;
use strict;
use warnings;
use parent 'Error::TypeTiny::Assertion';

sub target { $_[0]{target} }

# override
sub _build_message {
  my $e = shift;
  ( defined $e->target ? $e->target . q{'s return value } : 'Return value ' ) . $e->SUPER::_build_message();
}

1;
