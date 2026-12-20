package PDL::ML::Serve::MemoryGuard;

use 5.016;
use strict;
use warnings;

our $VERSION = '0.015';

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
