use Test2::V1
  -pragmas,
  -target => { CLASS => 'Class::Enumeration' },
  qw( dies end field is isa_ok lives object ok plan subtest );
use Test::API import => [ qw( public_ok ) ];

plan 8;

public_ok CLASS, qw( name ordinal value_of values names to_string to_number is );

ok defined( dies { CLASS->values } ), 'Not implemented';

ok defined( dies { CLASS->_new( 0, '' ) } ), 'The name cannot be empty';

ok defined( dies { CLASS->_new( 0, 'Locked', [] ) } ), 'Wrong custom attributes data structure (Raises FATAL warning)';

for ( qw( name ordinal ) ) {
  ok defined( dies { CLASS->_new( 0, Locked => { $_ => undef } ) } ), "Overriding $_ attribute is forbidden"
}

ok lives { CLASS->_new( 0, 'bread' ) }, 'Constructor called without custom attributes data structure';

subtest 'Constructor called with valid custom attributes data structure' => sub {
  plan 13;

  my $ordinal = 0;
  my $name    = 'BIG';
  my $ounces  = 8;
  isa_ok my $self = CLASS->_new( $ordinal, $name => { ounces => $ounces } ), CLASS;
  is $self, object { field name => $name; field ordinal => $ordinal; field ounces => $ounces; end() },
    'Check internal state (introspection)';
  is $self->ordinal, $ordinal, 'Get ordinal';
  is $self->name,    $name,    'Get name';

  is "$self",                $name,    'Default stringification';
  is sprintf( '%d', $self ), $ordinal, 'Default numification';
  ok $self == $ordinal, 'Compare enum object with its ordinal';
  my $other = CLASS->_new( 2, OVERWHELMING => { ounces => 16 } );
  ok $other > $self, 'The other enum object has a higher ordinal';
  ok 3 > $other,     'The other enum object ordinal is smaller than 3';

  ok $self->is( $self ), 'is() same';
  for ( ( 42, undef, $other ) ) {
    ok not( $self->is( $_ ) ), 'is() different'
  }
}
