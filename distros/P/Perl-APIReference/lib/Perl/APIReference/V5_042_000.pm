package Perl::APIReference::V5_042_000;
use strict;
use warnings;
use parent 'Perl::APIReference';
use Perl::APIReference::Data ();

sub new {
  my $class = shift;
  return bless({
    'index'      => Perl::APIReference::Data::index_for_version('5.042000'),
    perl_version => '5.042000',
  } => $class);
}

1;
