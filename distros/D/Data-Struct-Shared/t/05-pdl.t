use strict;
use warnings;
use POSIX ();
use Test::More;
use Data::Struct::Shared;

my $s = Data::Struct::Shared->new_memfd('pdl', [xy => 'f32[2,3]', n => 'i32']);
ok !exists $INC{'PDL/Lite.pm'}, 'loading the module does not load PDL';
eval { $s->as_pdl_alias('n') };
like $@, qr/scalar field/, 'PDL alias requires an array';

if (!Data::Struct::Shared::built_with_pdl()) {
    eval { $s->as_pdl_alias('xy') };
    like $@, qr/as_pdl_alias: unavailable \(built without PDL\)/, 'no-PDL build croaks cleanly';
    $s->set_at('xy', 1, 2, 4);
    is $s->get_at('xy', 1, 2), 4, 'arrays work in a no-PDL build';
    done_testing;
    exit;
}

{
    local @INC = (sub { die "PDL deliberately hidden\n" if $_[1] =~ m{^PDL(?:/|\.pm)}; return }, @INC);
    eval { $s->as_pdl_alias('xy') };
    like $@, qr/PDL not loadable: PDL deliberately hidden/, 'unloadable PDL croaks cleanly';
    ok !defined($INC{'PDL/Lite.pm'}), 'failed alias did not load PDL';
}
$s->set_at('xy', 1, 2, 4);
is $s->get_at('xy', 1, 2), 4, 'array works after PDL loading failure';

subtest 'zero-copy PDL' => sub {
    plan skip_all => 'PDL is not loadable' unless eval { require PDL::Lite; 1 };
    my $p = $s->as_pdl_alias('xy');
    isa_ok $p, 'PDL';
    is "" . $p->type, 'float', 'alias type matches f32';
    is_deeply [$p->dims], [3, 2], 'PDL dimensions reverse the stored row-major shape';
    is length(${ $p->get_dataref }), 24, 'alias reports the full data size';
    is $p->at(2, 1), 4, 'PDL reads live data in reversed axis order';
    $p += 2;
    is $s->get_at('xy', 1, 2), 6, 'in-place PDL writes through the mapping';
    is $s->get_at('xy', 0, 0), 2, 'in-place operation updates other elements';
    is $s->generation, 1, 'direct PDL writes do not auto-publish';
    my $copy = $p->copy;
    $copy += 100;
    is $s->get_at('xy', 0, 0), 2, 'a copy of the alias is detached';
    is $copy->at(0, 0), 102, 'the copy holds the aliased values';

    my $peer = Data::Struct::Shared->new_from_fd($s->memfd);
    local $SIG{ALRM} = sub { die "PDL fork timed out\n" };
    alarm 8;
    my $pid = fork();
    die "fork: $!" unless defined $pid;
    if (!$pid) {
        my $q = $peer->as_pdl_alias('xy');
        $q->set(1, 0, 19);
        $peer->touch;
        POSIX::_exit(0);
    }
    my $reaped = waitpid($pid, 0);
    my $status = $?;
    is $reaped, $pid, 'wait for PDL writer';
    is $status, 0, 'child PDL writer exited successfully';
    is $p->at(1, 0), 19, 'alias reads writes made through an independently attached child';
    is $s->generation, 2, 'touch published direct writes from child';
    alarm 0;

    $s->DESTROY;
    undef $s;
    $p->set(0, 1, 42);
    is $peer->get_at('xy', 1, 0), 42, 'alias keeps its mapping alive after handle destruction';
    undef $peer;
    is $p->at(0, 1), 42, 'alias remains readable with no other handle';

    for my $case (
        [i8 => -17, 'sbyte'], [i16 => -2000, 'short'], [i32 => -100_000, 'long'],
        [i64 => -7_000_000_000, 'longlong'], [u8 => 250, 'byte'], [u16 => 55000, 'ushort'],
        [u32 => 4_000_000_000, 'ulong'], [u64 => 18446744073709551610, 'ulonglong'],
        [f32 => 1.25, 'float'], [f64 => -3.125, 'double'],
    ) {
        my ($type, $value, $pdl_type) = @$case;
        my $a = Data::Struct::Shared->new(undef, [val => $type . '[2]']);
        my $alias = $a->as_pdl_alias('val');
        is "" . $alias->type, $pdl_type, "PDL type for $type";
        $a->set_at('val', 1, $value);
        is $alias->at(1), $value, "matching PDL representation for $type";
    }
    done_testing;
};

done_testing;
