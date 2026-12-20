use strict;
use warnings;
use Test::More;
use POSIX ();
use Scalar::Util qw(weaken);
use Data::Buffer::Shared;

my $str = Data::Buffer::Shared::Str->new_anon(1, 4);
ok(!$str->can('as_pdl_alias'), 'Str has no PDL alias');
ok(!exists $INC{'PDL/Core.pm'}, 'loading Buffer leaves PDL unloaded');

unless (Data::Buffer::Shared::built_with_pdl()) {
    my $buf = Data::Buffer::Shared::F64->new_anon(1);
    eval { $buf->as_pdl_alias };
    like($@, qr/built without PDL/, 'alias croaks without build-time PDL');
    done_testing;
    exit;
}

my @types = (
    [F64 => 'double', 'd'], [F32 => 'float', 'f'], [I32 => 'long', 'l'],
    [U8 => 'byte', 'C'], [I8 => 'sbyte', 'c'], [I16 => 'short', 's'],
    [U16 => 'ushort', 'S'], [U32 => 'ulong', 'L'],
    [I64 => 'longlong', 'q'], [U64 => 'ulonglong', 'Q'],
);
for my $type (@types) {
    my ($variant, $pdl_type, $pack_type) = @$type;
    my $class = "Data::Buffer::Shared::$variant";
    my $buf = $class->new_memfd("alias-$variant", 4);
    my $peer = $class->new_from_fd($buf->fd);
    $buf->set_slice(0, 5, 6, 7, 8);
    my $piddle = $buf->as_pdl_alias;
    isa_ok($piddle, 'PDL', "$variant alias");
    is("" . $piddle->type, $pdl_type, "$variant type matches");
    is_deeply([$piddle->dims], [4], "$variant alias is one-dimensional");
    is(${ $piddle->get_dataref }, pack("${pack_type}*", 5, 6, 7, 8),
        "$variant get_dataref returns the full byte image");
    my $updated = eval { $piddle->update_data_from(pack("${pack_type}*", 1, 2, 3, 4)); 1 };
    ok($updated, "$variant update_data_from accepts the full byte image") or diag $@;
    is_deeply([$peer->slice(0, 4)], [1, 2, 3, 4], "$variant update_data_from writes through");
    $piddle += 10;
    is_deeply([$peer->slice(0, 4)], [11, 12, 13, 14], "$variant += writes through");
    $piddle .= $piddle * 2;
    is_deeply([$buf->slice(0, 4)], [22, 24, 26, 28], "$variant .= writes through");
    $peer->set(1, 7);
    is($piddle->at(1), 7, "$variant alias sees Buffer writes");

    if ($variant =~ /^(?:F64|F32|I32|U8)$/) {
        my $pid = fork();
        defined $pid or die "fork: $!";
        if (!$pid) {
            POSIX::_exit(1) unless $piddle->at(1) == 7;
            $piddle->set(2, 99);
            $peer->set(3, 100);
            POSIX::_exit(0);
        }
        waitpid($pid, 0);
        is($?, 0, "$variant child sees parent's Buffer writes in the alias");
        is($buf->get(2), 99, "$variant parent sees child's PDL write through Buffer");
        is($piddle->at(3), 100, "$variant parent sees child's Buffer write through PDL");
    }

    my $weak = $buf;
    weaken($weak);
    undef $buf;
    ok(defined $weak, "$variant piddle keeps its Buffer alive");
    $piddle->set(0, 42);
    is($peer->get(0), 42, "$variant piddle still writes after dropping Buffer");
    undef $piddle;
    ok(!defined $weak, "$variant piddle releases its Buffer");
    is($peer->get(0), 42, "$variant data survives alias destruction");
}

my $empty = Data::Buffer::Shared::F64->new_anon(0)->as_pdl_alias;
is_deeply([$empty->dims], [0], 'empty buffer has a one-dimensional empty alias');

{
    local $INC{'PDL/Lite.pm'};
    delete $INC{'PDL/Lite.pm'};
    my $loads = 0;
    local @INC = (sub {
        return unless $_[1] eq 'PDL/Lite.pm';
        ++$loads;
        return \'1;';
    }, @INC);
    Data::Buffer::Shared::F64->new_anon(1)->as_pdl_alias;
    is($loads, 1, 'alias requires PDL::Lite even with a cached Core pointer');
}

my $buf = Data::Buffer::Shared::F64->new_memfd('alias-geometry', 4);
open my $fh, '+<&', $buf->fd or die "dup: $!";
defined sysseek($fh, 16, 0) or die "seek: $!";
syswrite($fh, pack('Q', 100)) == 8 or die "write: $!";
is_deeply([$buf->as_pdl_alias->dims], [4], 'alias uses capacity cached at attach');

done_testing;
