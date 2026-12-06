## no critic (ProhibitMagicNumbers)
use Test2::V1
  -pragmas,
  -target => { CLASS => 'TurnstileState' },
  qw( dies is isa_ok note ok plan subtest );

plan 2;

subtest 'Class method invocations' => sub {
  plan 10;

  for my $self ( CLASS->values ) {
    note my $name = $self->name;
    is "$self", $name, 'Check default stringification';
    isa_ok $self, CLASS;
    isa_ok $self, 'Class::Enumeration';
    ok $self->is( CLASS->value_of( $self->name ) ), 'Get enum object reference by name'
  }

  is [ CLASS->names ], [ qw( Locked Unlocked ) ], 'Get names of enum objects';

  ok defined( dies { CLASS->value_of( 'Initial' ) } ), 'No such enum object for the given name'
};

subtest 'Access enum attributes' => sub {
  plan 4;

  my $self = CLASS->value_of( 'Locked' );
  is $self->name,    'Locked', 'Get name';
  is $self->ordinal, 0,        'Get ordinal';

  $self = CLASS->value_of( 'Unlocked' );
  is $self->name,    'Unlocked', 'Get name';
  is $self->ordinal, 1,          'Get ordinal'
}
