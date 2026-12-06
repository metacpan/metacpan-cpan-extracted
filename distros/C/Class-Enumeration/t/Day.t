## no critic (ProhibitMagicNumbers)
use Test2::V1
  -pragmas,
  -target => { CLASS => 'Day' },
  qw( dies is isa_ok note ok plan subtest );
use Test::API import => [ qw( class_api_ok ) ];

plan 4;

# Class::Enumeration methods + values() method + predicate methods
isa_ok CLASS, 'Class::Enumeration';
class_api_ok CLASS, 'values', map { "is_Day_$_" } qw( Sun Mon Tue Wed Thu Fri Sat );

subtest 'Class method invocations' => sub {
  plan 30;

  for my $self ( CLASS->values ) {
    note my $name = $self->name;
    is "$self", $name, 'Check default stringification';
    isa_ok $self, CLASS;
    isa_ok $self, 'Class::Enumeration';
    ok $self->is( CLASS->value_of( $self->name ) ), 'Get enum object reference by name'
  }

  is [ CLASS->names ], [ map { "Day_$_" } qw( Sun Mon Tue Wed Thu Fri Sat ) ], 'Get names of enum objects';

  ok defined( dies { CLASS->value_of( 'initial' ) } ), 'No such enum object for the given name'
};

subtest 'Access enum attributes and use predicate methods' => sub {
  plan 8;

  my $name = 'Day_Sun';
  my $self = CLASS->value_of( $name );
  is $self->name,    $name, 'Get name';
  is $self->ordinal, 0,     'Get ordinal';
  ok $self->is_Day_Sun,        'Is Sunday';
  ok not( $self->is_Day_Mon ), 'Is not Monday'; ## no critic ( RequireTestLabels )

  $name = 'Day_Wed';
  $self = CLASS->value_of( $name );
  is $self->name,    $name, 'Get name';
  is $self->ordinal, 3,     'Get ordinal';
  ok $self->is_Day_Wed, 'Is Wednesday';
  ok not( $self->is_Day_Sat ), 'Is not Saturday' ## no critic ( RequireTestLabels )
}
