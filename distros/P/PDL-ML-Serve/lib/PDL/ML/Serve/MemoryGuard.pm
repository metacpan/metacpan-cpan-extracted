package PDL::ML::Serve::MemoryGuard;

use 5.016;
use strict;
use warnings;

our $VERSION = '0.018';

sub new {
    my ($class, %args) = @_;
    return bless {
        min_avail_kb => exists $args{min_avail_kb} ? $args{min_avail_kb} : 512 * 1024,
        max_swap_pct => exists $args{max_swap_pct} ? $args{max_swap_pct} : 80,
    }, $class;
}

sub read_meminfo {
    my ($self, $path) = @_;
    $path //= '/proc/meminfo';
    return {} unless -r $path;
    open my $fh, '<', $path or return {};
    my %info;
    while (my $line = <$fh>) {
        if ($line =~ /^(\w+):\s+(\d+)\s+kB/) {
            $info{$1} = int($2);
        }
    }
    close $fh;
    return \%info;
}

sub check_pressure {
    my ($self, $info) = @_;
    $info //= $self->read_meminfo;
    return (1, 'ok') unless %$info;

    my $avail = $info->{MemAvailable};
    if (defined $avail && $self->{min_avail_kb} > 0 && $avail < $self->{min_avail_kb}) {
        return (0, sprintf('low MemAvailable: %d kB < %d kB', $avail, $self->{min_avail_kb}));
    }

    my $swap_total = $info->{SwapTotal} // 0;
    my $swap_free  = $info->{SwapFree}  // $swap_total;
    if ($swap_total > 0 && $self->{max_swap_pct} < 100) {
        my $used_pct = 100.0 * ($swap_total - $swap_free) / $swap_total;
        if ($used_pct > $self->{max_swap_pct}) {
            return (0, sprintf('high swap usage: %.1f%% > %d%%', $used_pct, $self->{max_swap_pct}));
        }
    }

    return (1, 'ok');
}

1;

<<<<<<< HEAD
=pod

=head1 FUNCTIONS
=======
__END__

=head1 NAME

PDL::ML::Serve::MemoryGuard - Check whether the machine is short of memory

=head1 SYNOPSIS

    use PDL::ML::Serve;
    use PDL::ML::Serve::MemoryGuard;

    my $guard = PDL::ML::Serve::MemoryGuard->new(min_avail_kb => 1024 * 1024);
    my $srv   = PDL::ML::Serve->new(memory_guard => $guard);

=head1 DESCRIPTION

Compares the available memory and the used swap space with limits, so that
L<PDL::ML::Serve/admit> can refuse requests. It reads F</proc/meminfo>, and
reports no pressure on systems without that file.

=head1 METHODS
>>>>>>> upstream/main

=head2 new

=for ref

<<<<<<< HEAD
C<new> in L<PDL::ML::Serve::MemoryGuard> (PDL::ML::Serve::MemoryGuard public interface).
=======
Make a guard with its limits.

=for usage

    my $guard = PDL::ML::Serve::MemoryGuard->new(
        min_avail_kb => 512 * 1024,
        max_swap_pct => 80,
    );

These are the defaults. C<min_avail_kb> is the least available memory in kB, and
0 turns this check off. C<max_swap_pct> is the largest percentage of the swap
space that can be in use, and 100 turns this check off.
>>>>>>> upstream/main

=head2 read_meminfo

=for ref

<<<<<<< HEAD
C<read_meminfo> in L<PDL::ML::Serve::MemoryGuard> (PDL::ML::Serve::MemoryGuard public interface).
=======
Read the memory state of the system.

=for usage

    my $info = $guard->read_meminfo;
    my $info = $guard->read_meminfo($path);

Returns a hashref from names such as C<MemAvailable> to sizes in kB. Lines
without a size in kB, and names with characters other than letters, digits, and
underscores, are left out. The path is F</proc/meminfo> by default. Returns an
empty hashref if the file cannot be read.
>>>>>>> upstream/main

=head2 check_pressure

=for ref

<<<<<<< HEAD
C<check_pressure> in L<PDL::ML::Serve::MemoryGuard> (PDL::ML::Serve::MemoryGuard public interface).
=======
Say whether there is enough memory.

=for usage

    my ($ok, $reason) = $guard->check_pressure;
    my ($ok, $reason) = $guard->check_pressure({ MemAvailable => 100_000 });

Returns C<(1, 'ok')>, or 0 and a text with the limit that was passed. The hashref
has the keys C<MemAvailable>, C<SwapTotal>, and C<SwapFree> in kB. By default it
comes from L</read_meminfo>. A check whose values are missing is left out.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.
>>>>>>> upstream/main

=cut
