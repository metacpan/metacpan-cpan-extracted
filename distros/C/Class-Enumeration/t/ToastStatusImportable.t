## no critic (ProhibitMagicNumbers)
use constant CLASS => 'ToastStatusImportable'; ## no critic ( ProhibitConstantPragma )
use Test2::V1
  -pragmas,
  qw( dies imported_ok is isa_ok note ok plan subtest );
use Test::API import => [ qw( class_api_ok ) ];

use Importer CLASS() => ':all';

plan 5;

# Class::Enumeration methods + values() method + enum constants
my @enum_constants = qw( bread toasting toast burnt );
isa_ok 'Class::Enumeration';
class_api_ok CLASS, 'values', @enum_constants;

imported_ok qw( bread burnt toast toasting );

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

  ok defined( dies { CLASS->value_of( 'initial' ) } ), 'No such enum object for the given name'
};

subtest 'Access enum attributes and enum constants' => sub {
  plan 12;

  my $self = CLASS->value_of( 'bread' );
  ok $self->is( bread ), 'Access enum constant';
  is $self->name,    'bread', 'Get name';
  is $self->ordinal, 0,       'Get ordinal';

  $self = CLASS->value_of( 'toasting' );
  ok $self->is( toasting ), 'Access enum constant';
  is $self->name,    'toasting', 'Get name';
  is $self->ordinal, 1,          'Get ordinal';

  $self = CLASS->value_of( 'toast' );
  ok $self->is( toast ), 'Access enum constant';
  is $self->name,    'toast', 'Get name';
  is $self->ordinal, 2,       'Get ordinal';

  $self = CLASS->value_of( 'burnt' );
  ok $self->is( burnt ), 'Access enum constant';
  is $self->name,    'burnt', 'Get name';
  is $self->ordinal, 3,       'Get ordinal'
}
