## no critic (ProhibitMagicNumbers)
use Test2::V1
  -pragmas,
  -target => { CLASS => 'TrafficLight' },
  qw( dies is isa_ok note ok plan subtest );
use Test::API import => [ qw( class_api_ok ) ];

plan 4;

# Class::Enumeration methods + values() method + to_string() method + custom methods
isa_ok CLASS, 'Class::Enumeration';
class_api_ok CLASS, qw( values to_string action );

subtest 'Class method invocations' => sub {
  plan 14;

  for my $self ( CLASS->values ) {
    note my $name = $self->name;
    my $action = $self->action;
    is "$self", "$action if $name", 'Check overriden stringification';
    isa_ok $self, CLASS;
    isa_ok $self, 'Class::Enumeration';
    ok $self->is( CLASS->value_of( $self->name ) ), 'Get enum object reference by name'
  }

  is [ CLASS->names ], [ qw( GREEN ORANGE RED ) ], 'Get names of enum objects';

  ok defined( dies { CLASS->value_of( 'BLUE' ) } ), 'No such enum object for the given name'
};

subtest 'Access enum attributes' => sub {
  plan 9;

  my $self = CLASS->value_of( 'GREEN' );
  is $self->name,    'GREEN', 'Get name';
  is $self->ordinal, 0,       'Get ordinal';
  is $self->action,  'go',    'Get action';

  $self = CLASS->value_of( 'ORANGE' );
  is $self->name,    'ORANGE',    'Get name';
  is $self->ordinal, 2,           'Get ordinal';
  is $self->action,  'slow down', 'Get action';

  $self = CLASS->value_of( 'RED' );
  is $self->name,    'RED',  'Get name';
  is $self->ordinal, 4,      'Get ordinal';
  is $self->action,  'stop', 'Get action'
}
