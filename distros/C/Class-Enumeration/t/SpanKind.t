## no critic (ProhibitMagicNumbers)
use constant CLASS => 'SpanKind'; ## no critic ( ProhibitConstantPragma )
use Test2::V1
  -pragmas,
  qw( dies imported_ok is isa_ok note ok plan subtest );
use Test::API import => [ qw( class_api_ok ) ];

use Importer CLASS() => ':all';

plan 5;

# Class::Enumeration methods + values() method
my @enum_constants = qw( CLIENT SERVER PRODUCER CONSUMER INTERNAL );
isa_ok CLASS, 'Class::Enumeration';
class_api_ok CLASS, qw( values );

imported_ok @enum_constants;

subtest 'Class method invocations' => sub {
  plan 22;

  for my $self ( CLASS->values ) {
    note my $name = $self->name;
    is "$self", $name, 'Check default stringification';
    isa_ok $self, CLASS;
    isa_ok $self, 'Class::Enumeration';
    ok $self->is( CLASS->value_of( $self->name ) ), 'Get enum object reference by name'
  }

  is [ CLASS->names ], [ @enum_constants ], 'Get names of enum objects';

  ok defined( dies { CLASS->value_of( 'initial' ) } ), 'No such enum object for the given name'
};

subtest 'Access enum attributes and enum constants' => sub {
  plan 15;

  my $self = CLASS->value_of( 'CLIENT' );
  ok $self->is( CLIENT ), 'Access enum constant';
  is $self->name,    'CLIENT', 'Get name';
  is $self->ordinal, 0,        'Get ordinal';

  $self = CLASS->value_of( 'SERVER' );
  ok $self->is( SERVER ), 'Access enum constant';
  is $self->name,    'SERVER', 'Get name';
  is $self->ordinal, 1,        'Get ordinal';

  $self = CLASS->value_of( 'PRODUCER' );
  ok $self->is( PRODUCER ), 'Access enum constant';
  is $self->name,    'PRODUCER', 'Get name';
  is $self->ordinal, 2,          'Get ordinal';

  $self = CLASS->value_of( 'CONSUMER' );
  ok $self->is( CONSUMER ), 'Access enum constant';
  is $self->name,    'CONSUMER', 'Get name';
  is $self->ordinal, 3,          'Get ordinal';

  $self = CLASS->value_of( 'INTERNAL' );
  ok $self->is( INTERNAL ), 'Access enum constant';
  is $self->name,    'INTERNAL', 'Get name';
  is $self->ordinal, 4,          'Get ordinal'
}
