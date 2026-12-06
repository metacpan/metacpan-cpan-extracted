## no critic (ProhibitMagicNumbers)
use Test2::V1
  -pragmas,
  -target => { CLASS => 'CoffeeSize' },
  qw( dies is isa_ok note ok plan subtest );

plan 2;

subtest 'Class method invocations' => sub {
  plan 14;

  for my $self ( CLASS->values ) {
    note my $name = $self->name;
    is "$self", $name, 'Check default stringification';
    isa_ok $self, CLASS;
    isa_ok $self, 'Class::Enumeration';
    ok $self->is( CLASS->value_of( $self->name ) ), 'Get enum object reference by name'
  }

  is [ CLASS->names ], [ qw( BIG HUGE OVERWHELMING ) ], 'Get names of enum objects';

  ok defined( dies { CLASS->value_of( 'INITIAL' ) } ), 'No such enum object for the given name'
};

subtest 'Access enum attributes' => sub {
  plan 10;

  my $self = CLASS->value_of( 'BIG' );
  is $self->name,    'BIG', 'Get name';
  is $self->ordinal, 0,     'Get ordinal';
  is $self->ounces,  8,     'Get ounces';

  $self = CLASS->value_of( 'HUGE' );
  is $self->name,    'HUGE', 'Get name';
  is $self->ordinal, 1,      'Get ordinal';
  is $self->ounces,  10,     'Get ounces';

  $self = CLASS->value_of( 'OVERWHELMING' );
  is $self->name,    'OVERWHELMING', 'Get name';
  is $self->ordinal, 2,              'Get ordinal';
  is $self->ounces,  16,             'Get ounces';

  ok not( CLASS->value_of( 'BIG' )->is( CLASS->value_of( 'HUGE' ) ) ), 'BIG and HUGE are different enum objects'
}
