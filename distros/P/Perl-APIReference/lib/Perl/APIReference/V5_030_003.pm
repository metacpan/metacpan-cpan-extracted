package Perl::APIReference::V5_030_003;
use strict;
use warnings;
use parent 'Perl::APIReference';
use Perl::APIReference::Data ();

sub new {
  my $class = shift;
  return bless({
    'index'      => Perl::APIReference::Data::index_for_version('5.030003'),
    perl_version => '5.030003',
  } => $class);
}

1;
