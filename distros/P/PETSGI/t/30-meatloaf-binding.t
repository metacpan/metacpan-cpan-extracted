use strict;
use warnings;
use Test::More;

use PETSGI::Binding::Meatloaf;
use PETSGI::Directory::Entry;
use PETSGI::Response;
use PETSGI::Test::Meatloaf;

my $binding = PETSGI::Binding::Meatloaf->new(
    header => 'PETSGI TEST',
    include_server_info => 0,
);

my $resolve = $binding->normalize(method => 'GET', path => '/games');
is $resolve->operation, 'RESOLVE', 'path GET resolves resource or directory';
is $resolve->resource, 'games', 'path becomes resource';
is $resolve->binding, 'meatloaf', 'binding identified';
is $resolve->target, 'c64', 'C64 target identified';
ok $resolve->fresh, 'Meatloaf GET is one fresh transfer';

my $query_read = $binding->normalize(
    method => 'GET', path => '/ignored', query => { op => 'read', file => 'DEMO.PRG' },
);
is $query_read->operation, 'READ', 'canonical query API supported';
is $query_read->resource, 'DEMO.PRG', 'query resource supported';

my @entries = (
    PETSGI::Directory::Entry->new(name => 'GAMES', type => 'DIR', is_dir => 1),
    PETSGI::Directory::Entry->new(name => 'HELLO.PRG', type => 'PRG', size => 513),
);
my $response = PETSGI::Response->directory(\@entries, metadata => { title => 'ARCHIVE' });
my $wire = $binding->encode_response($response, $resolve);
is unpack('v', substr($wire->{body}, 0, 2)), 0x0401, 'Meatloaf listing uses compatibility load address';
is $wire->{headers}{'Content-Disposition'}, 'attachment; filename="index.prg"', 'directory filename header';

my @lines = PETSGI::Test::Meatloaf::_parse_directory($wire->{body});
is $lines[0]{number}, 0, 'directory header line number';
like $lines[0]{text}, qr/ARCHIVE/, 'directory header encoded';
my ($hello) = grep { $_->{text} =~ /HELLO\.PRG/ } @lines;
ok $hello, 'file entry encoded';
is $hello->{number}, 3, 'file size converted to 256-byte blocks';
my ($games) = grep { $_->{text} =~ /GAMES/ } @lines;
is $games->{number}, 0, 'directory has zero blocks';

my $bytes = $binding->encode_response(PETSGI::Response->bytes("PRG\0DATA", filename => 'DEMO.PRG'), $resolve);
is $bytes->{body}, "PRG\0DATA", 'file bytes passed through';
like $bytes->{headers}{'Content-Disposition'}, qr/DEMO\.PRG/, 'file name header emitted';

my $head = $binding->normalize(method => 'HEAD', path => '/HELLO.PRG');
is $head->operation, 'RESOLVE', 'HEAD resolves files and directories';
my $head_wire = $binding->encode_response(PETSGI::Response->bytes("PRG\0DATA", filename => 'HELLO.PRG'), $head);
is $head_wire->{headers}{'Content-Length'}, 8, 'HEAD advertises byte length';
my $dir_head = $binding->encode_response($response, $binding->normalize(method => 'HEAD', path => '/'));
is $dir_head->{headers}{'Content-Length'}, length($wire->{body}), 'HEAD advertises directory response length';
done_testing;
