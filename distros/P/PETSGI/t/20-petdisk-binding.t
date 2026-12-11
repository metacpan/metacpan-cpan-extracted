use strict;
use warnings;
use Test::More;
use MIME::Base64 qw(encode_base64);

use PETSGI::Binding::PETdiskMax;
use PETSGI::Directory::Entry;
use PETSGI::Response;

my $binding = PETSGI::Binding::PETdiskMax->new(page_size => 20);

my $dir = $binding->normalize(method => 'GET', query => { d => 1, p => 2 });
is $dir->operation, 'DIRECTORY', 'directory operation normalized';
is $dir->page, 2, 'directory page normalized';
is $dir->binding, 'petdisk-max', 'binding identified';
is $dir->target, 'pet40', 'PET target identified';

my $stat = $binding->normalize(method => 'GET', query => { file => 'A.PRG', l => 1 });
is $stat->operation, 'STAT', 'stat normalized';
ok $stat->fresh, 'stat starts materialization';

my $read = $binding->normalize(method => 'GET', query => { file => 'A.PRG', s => 12, e => 25 });
is $read->operation, 'READ', 'read normalized';
is $read->start, 12, 'range start';
is $read->end, 25, 'range end';
ok !$read->fresh, 'range read reuses materialization';

my $create = $binding->normalize(
    method => 'PUT',
    query  => { f => 'POST.SEQ', n => 1, b64 => 1 },
    body   => encode_base64("HELLO\0", ''),
);
is $create->operation, 'CREATE', 'first PUT normalized';
is $create->body, "HELLO\0", 'base64 PUT decoded';

my $append = $binding->normalize(method => 'PUT', query => { f => 'POST.SEQ' }, body => 'X');
is $append->operation, 'APPEND', 'later PUT normalized';

my $update = $binding->normalize(
    method => 'PUT', query => { f => 'DISK.D64', u => 1, s => 10, e => 13 }, body => 'XYZ',
);
is $update->operation, 'UPDATE', 'range PUT normalized';
is $update->start, 10, 'update start';

my @entries = map {
    PETSGI::Directory::Entry->new(name => $_, type => 'PRG', size => 1)
} qw(ONE.PRG TWO.PRG THREE.PRG);
my $response = PETSGI::Response->directory(\@entries);
my $wire0 = $binding->encode_response($response,
    $binding->normalize(method => 'GET', query => { d => 1, p => 0 }));
like $wire0->{body}, qr/ONE\.PRG\n/, 'first page contains first entry';
ok length($wire0->{body}) <= 21, 'directory page remains close to configured bound';

my $wire9 = $binding->encode_response($response,
    $binding->normalize(method => 'GET', query => { d => 1, p => 9 }));
is $wire9->{body}, "\n", 'out-of-range page is end marker';

my $stat_wire = $binding->encode_response(PETSGI::Response->stat(321), $stat);
is $stat_wire->{body}, "321\r\n", 'stat encoded for PETdisk';

my $bytes_wire = $binding->encode_response(PETSGI::Response->bytes("\x01\x02"), $read);
is $bytes_wire->{body}, "\x01\x02", 'binary read passed through';

done_testing;
