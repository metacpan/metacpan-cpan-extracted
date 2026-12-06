## no critic (ProhibitMagicNumbers)
use Test2::V1
  -pragmas,
  -target => { CLASS => 'LockFlag' },
  qw( dies imported_ok is isa_ok note ok plan subtest );
BEGIN { CLASS->import( ':all' ) }
use Test::API import => [ qw( class_api_ok ) ];

plan 5;

# Class::Enumeration methods + values() method + enum constants
my @enum_constants = qw( LOCK_SH LOCK_EX LOCK_NB LOCK_UN );
isa_ok CLASS, 'Class::Enumeration';
class_api_ok CLASS, 'values', @enum_constants;

imported_ok @enum_constants;

subtest 'Class method invocations' => sub {
  plan 18;

  for my $self ( CLASS->values ) {
    note my $name = $self->name;
    is "$self", $name, 'Check default stringification';
    isa_ok $self, CLASS;
    isa_ok $self, 'Class::Enumeration';
    ok $self->is( CLASS->value_of( $self->name ) ), 'Get enum object reference by name'
  }

  is [ CLASS->names ], [ @enum_constants ], 'Get names of enum objects';

  ok defined( dies { CLASS->value_of( 'LOCK_WRITE' ) } ), 'No such enum object for the given name'
};

subtest 'Access enum attributes and enum constants' => sub {
  plan 12;

  my $self = CLASS->value_of( 'LOCK_SH' );
  ok $self->is( LOCK_SH ), 'Access enum constant';
  is $self->name,    'LOCK_SH', 'Get name';
  is $self->ordinal, 1,         'Get ordinal';

  $self = CLASS->value_of( 'LOCK_EX' );
  ok $self->is( LOCK_EX ), 'Access enum constant';
  is $self->name,    'LOCK_EX', 'Get name';
  is $self->ordinal, 2,         'Get ordinal';

  $self = CLASS->value_of( 'LOCK_NB' );
  ok $self->is( LOCK_NB ), 'Access enum constant';
  is $self->name,    'LOCK_NB', 'Get name';
  is $self->ordinal, 4,         'Get ordinal';

  $self = CLASS->value_of( 'LOCK_UN' );
  ok $self->is( LOCK_UN ), 'Access enum constant';
  is $self->name,    'LOCK_UN', 'Get name';
  is $self->ordinal, 8,         'Get ordinal'
}
