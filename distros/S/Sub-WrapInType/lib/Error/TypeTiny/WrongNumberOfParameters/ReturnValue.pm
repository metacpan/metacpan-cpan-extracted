package Error::TypeTiny::WrongNumberOfParameters::ReturnValue;
use 5.010001;
use strict;
use warnings;
use parent 'Error::TypeTiny::WrongNumberOfParameters';

# override
sub _build_message {
  my $e = shift;
   
  my $base = 'Wrong number of return values';
  if ( $e->has_target ) {
    $base .= sprintf( ' on %s', $e->target );
  }
   
  if ( $e->has_minimum and $e->has_maximum and $e->minimum == $e->maximum ) {
    return sprintf(
      "%s; got %d; expected %d",
      $base,
      $e->got,
      $e->minimum,
    );
  }
  elsif ( $e->has_minimum and $e->has_maximum and $e->minimum < $e->maximum ) {
    return sprintf(
      "%s; got %d; expected %d to %d",
      $base,
      $e->got,
      $e->minimum,
      $e->maximum,
    );
  }
  elsif ( $e->has_minimum ) {
    return sprintf(
      "%s; got %d; expected at least %d",
      $base,
      $e->got,
      $e->minimum,
    );
  }
  elsif ( $e->has_maximum ) {
    return sprintf(
      "%s; got %d; expected at most %d",
      $base,
      $e->got,
      $e->maximum,
    );
  }
  else {
    return sprintf(
      "%s; got %d",
      $base,
      $e->got,
    );
  }
}

1;
