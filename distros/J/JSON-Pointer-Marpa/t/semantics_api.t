use Test2::V1
  -pragmas,
  -target => { CLASS => 'JSON::Pointer::Marpa::Semantics' },
  qw( plan );
use Test::API import => [ qw( public_ok ) ];

plan 1;

public_ok CLASS,
  qw( SLASH TILDE new bail concat array_index_dereferencing next_array_index_dereferencing object_name_dereferencing get_crv set_crv )
