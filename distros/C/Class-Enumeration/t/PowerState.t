## no critic (ProhibitMagicNumbers)
use Test2::V1
  -pragmas,
  -target => { CLASS => 'PowerState' },
  qw( dies is isa_ok note ok plan subtest );
use Test::API import => [ qw( class_api_ok ) ];

plan 4;

# Class::Enumeration methods + values() method + TO_JSON() method
isa_ok CLASS, 'Class::Enumeration';
class_api_ok CLASS, qw( values TO_JSON );

subtest 'Class method invocations' => sub {
  plan 10;

  for my $self ( CLASS->values ) {
    note my $name = $self->name;
    is "$self", $name, 'Check default stringification';
    isa_ok $self, CLASS;
    isa_ok $self, 'Class::Enumeration';
    ok $self->is( CLASS->value_of( $self->name ) ), 'Get enum object reference by name'
  }

  is [ CLASS->names ], [ qw( OFF ON ) ], 'Get names of enum objects';

  ok defined( dies { CLASS->value_of( 'INITIAL' ) } ), 'No such enum object for the given name'
};

subtest 'Access enum attributes and check default TO_JSON implementation' => sub {
  plan 6;

  my $self = CLASS->value_of( 'OFF' );
  is $self->name,    'OFF', 'Get name';
  is $self->TO_JSON, 'OFF', 'Call TO_JSON';
  is $self->ordinal, 0,     'Get ordinal';

  $self = CLASS->value_of( 'ON' );
  is $self->name,    'ON', 'Get name';
  is $self->TO_JSON, 'ON', 'Call TO_JSON';
  is $self->ordinal, 1,    'Get ordinal';
}
