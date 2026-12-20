use strict;
use warnings;
use Config;
use Test::More;
use Scalar::Util qw(weaken);
use POSIX qw(_exit);
use Data::TripleBuffer::Shared;

my $class = 'Data::TripleBuffer::Shared';
my $tb = $class->new(undef, 'f32', [3, 2]);
my $built_with_pdl = Data::TripleBuffer::Shared::built_with_pdl();
ok !exists $INC{'PDL/Core.pm'}, 'loading the distribution does not load PDL';
my $slot = $tb->writer_slot;
{
    local @INC = (sub {
        die "PDL intentionally unavailable\n" if $_[1] =~ m{^PDL(?:/|\.pm)};
        return;
    }, @INC);
    eval { $tb->as_pdl_alias($slot) };
    my $error = $built_with_pdl ? qr/PDL intentionally unavailable/ : qr/built with PDL installed/;
    like $@, $error,
        'alias cleanly croaks when PDL cannot load';
}
$tb->abort($slot);

SKIP: {
    skip 'built without PDL support', 2 unless $built_with_pdl;
    skip 'requires a Perl built with ithreads', 2 unless $Config{useithreads};
    require threads;
    for my $interpreter (1, 2) {
        my $worker = threads->create(sub {
            my $buffer = $class->new(undef, 'f32', [1]);
            my $claim = $buffer->writer_slot;
            my $alias = $buffer->as_pdl_alias($claim);
            return exists $INC{'PDL/Lite.pm'} && $alias->nelem == 1;
        });
        ok $worker->join, "PDL loaded independently in interpreter $interpreter";
    }
}

SKIP: {
    skip 'built without PDL support', 12 unless $built_with_pdl;
    require PDL;
    $slot = $tb->writer_slot;
    my $probe = eval { $tb->as_pdl_alias($slot) };
    ok defined $probe, 'created alias with PDL C API' or BAIL_OUT($@);
    is_deeply [$probe->dims], [2, 3], 'reversed dimensions match PDL order';
    is "" . $probe->type, 'float', 'alias element type matches f32';
    my $original = pack('f*', 1 .. 6);
    $tb->write($slot, $original);
    is ${$probe->get_dataref}, $original, 'writer dataref contains the full byte image';
    my $replacement = pack('f*', 7 .. 12);
    ok eval { $probe->update_data_from($replacement); 1 }, 'update_data_from accepts one frame'
        or diag $@;
    is unpack('P' . length($replacement), pack('J', $tb->ptr($slot))), $replacement,
        'update_data_from writes through to the mapping';
    my $weak = $tb;
    weaken $weak;
    undef $tb;
    ok defined $weak, 'alias keeps its mapping alive';
    $weak->abort($slot);
    undef $probe;
    ok !defined $weak, 'mapping owner freed after alias dies';

    $tb = $class->new(undef, 'f32', [3, 2]);
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        my $ok = eval {
            my $claim = $tb->writer_slot;
            my $alias = $tb->as_pdl_alias($claim);
            $alias .= 7;
            $alias += 1.5;
            $alias->set(1, 2, 19.5);
            undef $alias;
            $tb->publish($claim, 3.5);
            1;
        };
        warn $@ unless $ok;
        _exit($ok ? 0 : 1);
    }
    waitpid($pid, 0);
    is $?, 0, 'child performed in-place PDL writes';
    ($slot) = $tb->acquire_latest;
    is_deeply [unpack 'f*', $tb->read($slot)], [(8.5) x 5, 19.5],
        'in-place PDL writes reached the mmap across fork';
    my $view = $tb->as_pdl_alias($slot);
    is $view->at(1, 2), 19.5, 'reader alias sees mapped frame data';
    is ${$view->get_dataref}, pack('f*', (8.5) x 5, 19.5), 'reader dataref contains the full byte image';
    undef $view;
    $tb->release($slot);
}

done_testing;
