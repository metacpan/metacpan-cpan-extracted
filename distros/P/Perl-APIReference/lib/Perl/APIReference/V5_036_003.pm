package Perl::APIReference::V5_036_003;
use strict;
use warnings;
use parent 'Perl::APIReference';
use Perl::APIReference::Data ();

sub new {
  my $class = shift;
  return bless({
    'index'      => Perl::APIReference::Data::index_for_version('5.036003'),
    perl_version => '5.036003',
  } => $class);
}

1;
