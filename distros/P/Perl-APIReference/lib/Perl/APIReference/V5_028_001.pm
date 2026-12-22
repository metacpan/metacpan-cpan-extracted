package Perl::APIReference::V5_028_001;
use strict;
use warnings;
use parent 'Perl::APIReference';
use Perl::APIReference::Data ();

sub new {
  my $class = shift;
  return bless({
    'index'      => Perl::APIReference::Data::index_for_version('5.028001'),
    perl_version => '5.028001',
  } => $class);
}

1;
