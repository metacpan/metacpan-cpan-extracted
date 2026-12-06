# Per-direction FNA path state for the 0.80 record protocol.
package Crypt::FNA::Exchange::Path;

use strict;
use warnings;
use Carp qw(croak);

use constant MIN_MAGIC => 16;
use constant MAX_MAGIC => 64;
use constant MAX_VERTEX => 281474976710655;  # exact segment arithmetic through 2^48 - 1

sub new {
    my ($class) = @_;
    return bless { send=>[0,512,512], recv=>[0,512,512] }, $class;
}

# Uniform selection over allowed byte lengths, including when one or two
# lengths are excluded to vary the number of vertices in successive records.
sub _length_except {
    my %exclude = map { $_ => 1 } grep { defined } @_;
    my @lengths = grep { !$exclude{$_} } MIN_MAGIC .. MAX_MAGIC;
    my $limit = int(256 / @lengths) * @lengths;
    while (1) {
        my $value = ord(Crypt::FNA::Exchange::_random_bytes(1));
        return $lengths[$value % @lengths] if $value < $limit;
    }
}

sub wrap {
    my ($self,$plain) = @_;
    my $size = $self->{requested};
    $size = _length_except($self->{sent_size}) unless defined $size;
    my $next = _length_except($size,$self->{received_size});
    return chr($size) . Crypt::FNA::Exchange::_random_bytes($size) . $plain . '|' . $next;
}

sub _endpoint {
    my ($origin,$octets,$x,$y) = @_;
    my $k = $origin->[0] + 5 * length($octets);
    $k += $_ for unpack('C*',$octets);
    croak 'FNA path exhausted; start a new session' if $k > MAX_VERTEX;
    return [$k,0+$x,0+$y];
}

sub sent {
    my ($self,$octets,$x,$y) = @_;
    $self->{send} = _endpoint($self->{send},$octets,$x,$y);
    $self->{sent_size} = ord(substr($octets,16,1));
    delete $self->{requested};
}

sub received {
    my ($self,$octets,$x,$y) = @_;
    # A constant-width trailer also handles arbitrary embedded NULs and pipes.
    my $length = length($octets);
    croak 'Invalid FNA magic envelope' if $length < 16 + 1 + MIN_MAGIC + 3;
    my $size = ord(substr($octets,16,1));
    my $data_length = $length - 17 - $size - 3;
    my ($next) = substr($octets,-3) =~ /\A\|([0-9]{2})\z/;
    croak 'Invalid FNA magic envelope' unless $size >= MIN_MAGIC && $size <= MAX_MAGIC &&
        $data_length >= 0 && defined($next) && $next >= MIN_MAGIC && $next <= MAX_MAGIC;
    my $plain = substr($octets,17+$size,$data_length);
    $self->{recv} = _endpoint($self->{recv},$octets,$x,$y);
    $self->{received_size} = $size;
    $self->{requested} = 0+$next;
    return $plain;
}

package Crypt::FNA::Exchange::Path::Geometry;

use strict;
use warnings;
use Carp qw(croak);
our @ISA = ('Crypt::FNA::Exchange::Geometry');

sub init_geometry {
    my ($self,$rho) = @_;
    my (undef,undef,$step) = $self->SUPER::init_geometry($rho);
    my $cursor = $self->{origin};
    # The shared FNA codec divides the two starting coordinates by magic.
    return ($cursor->[1]*$self->magic,$cursor->[2]*$self->magic,$step);
}

sub set_starting_angle {
    my ($self) = @_;
    my ($rho,@degrees) = $self->SUPER::set_starting_angle();
    # These are the base headings after the first rho updates of the FNA
    # recurrence. They can be computed directly even when resuming far ahead.
    for my $k (0 .. $rho-1) {
        $self->{angle}[$k] = $self->evaluate_this_angle($k,$rho);
    }
    $self->{parents} = {};
    return ($rho,@degrees);
}

sub _heading {
    my ($self,$k,$rho) = @_;
    return $self->{angle}[$k] if $k < $rho;
    my $cache = $self->{parents};
    return $cache->{$k} if exists $cache->{$k};
    my $parent = int($k/$rho);
    my $child = $k - $rho*$parent;
    return $cache->{$k} = Crypt::FNA::mod($self->_heading($parent,$rho) + $self->{angle}[$child]);
}

sub crypt_fract {
    my ($self,$rho,$zoom,$step,$x,$y,$count,$start) = @_;
    my $first = $self->{origin}[0] + $start;
    my $end = $first + $count;
    croak 'FNA path exhausted; start a new session' if $end > Crypt::FNA::Exchange::Path::MAX_VERTEX();
    for (my $k = $first; $k < $end; ++$k) {
        my $parent = int($k/$rho);
        my $child = $k - $rho*$parent;
        my $heading = $self->_heading($parent,$rho) + $self->{angle}[$child];
        $x = Crypt::FNA::round($x - $step*cos($heading), Crypt::FNA::float());
        $y = Crypt::FNA::round($y - $step*sin($heading), Crypt::FNA::float());
    }
    return ($x,$y,$start+$count);
}

sub _recover {
    my ($self,@coordinates) = @_;
    my ($rho) = $self->set_starting_angle;
    my (undef,undef,$step) = $self->init_geometry($rho);
    my $magic = $self->magic;
    $step += $magic;
    my ($x,$y) = @{$self->{origin}}[1,2];
    my $position = 0;
    my $decoded = '';
    for (my $i = 0; $i < @coordinates; $i += 2) {
        # A byte always travels magic + 1 through magic + 256 segments.
        ($x,$y,$position) = $self->crypt_fract($rho,1,$step,$x,$y,$magic,$position);
        my $found;
        for my $byte (0 .. 255) {
            ($x,$y,$position) = $self->crypt_fract($rho,1,$step,$x,$y,1,$position);
            if ($x == $coordinates[$i] && $y == $coordinates[$i+1]) {
                $found = $byte;
                last;
            }
        }
        return undef unless defined $found;
        $decoded .= chr($found);
    }
    return $decoded;
}

1;
