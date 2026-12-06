use Test2::V1
  -pragmas,
  -target => { CLASS => 'TurnstileStateMachine' },
  qw( dies imported_ok is isa_ok isnt note ok plan subtest );
BEGIN { CLASS->import( ':all' ) }

plan 4;

my @enum_constants = qw( Locked Unlocked );
imported_ok @enum_constants;

subtest 'Class method invocations' => sub {
  plan 10;

  for my $self ( CLASS->values ) {
    note my $name = $self->name;
    is "$self", $name, 'Check default stringification';
    isa_ok $self, CLASS;
    isa_ok $self, 'Class::Enumeration';
    ok $self->is( CLASS->value_of( $self->name ) ), 'Get enum object reference by name'
  }

  is [ CLASS->names ], [ @enum_constants ], 'Get names of enum objects';

  isnt dies { CLASS->value_of( 'Initial' ) }, undef, 'No such enum object for the given name'
};

subtest 'Access enum attributes' => sub {
  plan 4;

  my $self = CLASS->value_of( 'Locked' );
  is $self->name,    'Locked', 'Get name';
  is $self->ordinal, 0,        'Get ordinal';

  $self = CLASS->value_of( 'Unlocked' );
  is $self->name,    'Unlocked', 'Get name';
  is $self->ordinal, 1,          'Get ordinal'
};

subtest 'Trigger state transitions' => sub {
  plan 7;

  # Set initial state
  isa_ok my $state = Locked, CLASS;
  isnt dies { $state->do_something( 'foo' ) }, undef, 'Wrong input';
  ok $state->do_something( 'push' )->is( Locked ),   'Still locked';
  ok $state->do_something( 'coin' )->is( Unlocked ), 'Now unlocked';
  isnt dies { $state->do_something( 'foo' ) }, undef, 'Wrong input';
  ok $state->do_something( 'coin' )->is( Unlocked ), 'Still unlocked';
  ok $state->do_something( 'push' )->is( Locked ),   'Locked again'
}
