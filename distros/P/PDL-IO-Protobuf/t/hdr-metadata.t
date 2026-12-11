use strict;
use warnings;
use Test::More;
use PDL::IO::Protobuf qw(from_protobuf);

my $pdl = from_protobuf({ vals => [1.0, 2.0, 3.0] }, 'vals', proto_type => 'float', doc_string => 'demo');
is($pdl->hdr->{name},             'vals',     'hdr->{name}');
is($pdl->hdr->{format},           'protobuf', 'hdr->{format}');
is($pdl->hdr->{meta}{doc_string}, 'demo',     'hdr->{meta}{doc_string}');
is($pdl->hdr->{meta}{proto_type}, 'float',    'hdr->{meta}{proto_type}');

done_testing;
