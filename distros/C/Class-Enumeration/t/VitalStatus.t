## no critic (ProhibitMagicNumbers)
use Test2::V1
  -pragmas,
  -target => { CLASS => 'VitalStatus' },
  qw( dies is isa_ok note ok plan subtest );
use Test::API import => [ qw( class_api_ok ) ];

plan 4;

# Class::Enumeration methods + values() method + predicate methods
isa_ok CLASS, 'Class::Enumeration';
class_api_ok CLASS, qw( values is_dead is_alive );

subtest 'Class method invocations' => sub {
  plan 10;

  for my $self ( CLASS->values ) {
    note my $name = $self->name;
    is "$self", $name, 'Check default stringification';
    isa_ok $self, CLASS;
    isa_ok $self, 'Class::Enumeration';
    ok $self->is( CLASS->value_of( $self->name ) ), 'Get enum object reference by name'
  }

  is [ CLASS->names ], [ qw( dead alive ) ], 'Get names of enum objects';

  ok defined( dies { CLASS->value_of( 'initial' ) } ), 'No such enum object for the given name'
};

subtest 'Access enum attributes and use predicate methods' => sub {
  plan 8;

  my $self = CLASS->value_of( 'dead' );
  is $self->name,    'dead', 'Get name';
  is $self->ordinal, 0,      'Get ordinal';
  ok $self->is_dead,         'Is dead';
  ok not( $self->is_alive ), 'Is not alive'; ## no critic ( RequireTestLabels )

  $self = CLASS->value_of( 'alive' );
  is $self->name,    'alive', 'Get name';
  is $self->ordinal, 1,       'Get ordinal';
  ok $self->is_alive, 'Is alive';
  ok not( $self->is_dead ), 'Is not dead' ## no critic ( RequireTestLabels )
}
