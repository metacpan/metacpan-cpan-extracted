package PDL::ML::Engine::LibTorch;

use 5.016;
use strict;
use warnings;
use Carp         qw(croak);
use Scalar::Util qw(blessed);
use PDL::LiteF;
use XSLoader;

our $VERSION = '0.016';
XSLoader::load('PDL::ML::Engine::LibTorch', $VERSION);

sub engine_name     { return 'libtorch'; }
sub backend_version { return $VERSION; }
sub integer_type    { return PDL::longlong(); }

sub available_devices {
  my @devs;
  push @devs, 'cuda' if has_cuda();
  push @devs, 'mps'  if has_mps();
  push @devs, 'cpu';
  return @devs;
}

sub load {
  my ($class, $path, %opts) = @_;
  croak 'Usage: PDL::ML::Engine::LibTorch->load($path, %opts)'
    unless defined $path && length $path;

  my $req = $opts{device} // 'auto';
  my ($device, $use_cuda) = ('cpu', 0);
  if ($req eq 'auto') {
    if (has_cuda()) {
      $device   = 'cuda:0';
      $use_cuda = 1;
    }
  } elsif ($req eq 'cpu') {
    $device = 'cpu';
  } elsif ($req =~ /\Acuda(?::([0-9]+))?\z/) {
    my $ord = $1 // 0;
    croak "Device '$req' is not available (CUDA not enabled in this LibTorch build)"
      unless has_cuda() && $ord == 0;
    $device   = "cuda:$ord";
    $use_cuda = 1;
  } else {
    croak "Device '$req' is not supported by PDL::ML::Engine::LibTorch";
  }

  my $self = $class->new(model => $path, cuda => $use_cuda);
  $self->{device} = $device;
  return $self;
}

sub new {
  my ($class, %args) = @_;
  croak 'model => $path is required' unless defined $args{model};
  my $ptr = _xs_load($args{model}, $args{cuda} ? 1 : 0);
  return bless {
    _ptr   => $ptr,
    model  => $args{model},
    device => ($args{cuda} ? 'cuda:0' : 'cpu'),
  }, $class;
}

my %PDL_TO_CODE = (
  float    => 0,
  double   => 1,
  long     => 2,
  longlong => 3,
);
my %CODE_TO_PDL = (
  0 => sub { PDL::float() },
  1 => sub { PDL::double() },
  2 => sub { PDL::long() },
  3 => sub { PDL::longlong() },
);

sub device { return $_[0]->{device} // 'cpu'; }

sub inputs {
  my ($self) = @_;
  my $n = $self->{_ptr} ? _xs_input_count($self->{_ptr}) : 1;
  return [ map { { name => "input_$_", dims => [-1], type => PDL::float() } } (0 .. $n - 1) ];
}

sub outputs { return [ { name => 'output_0', dims => [-1], type => PDL::float() } ]; }

sub run {
  my ($self, $in) = @_;
  croak 'run() expects a hashref of input ndarrays' unless ref($in) eq 'HASH';
  croak "Missing required input 'input_0'" unless exists $in->{input_0};
  for my $k (keys %$in) {
    croak "Unknown input '$k'" unless $k eq 'input_0';
  }
  my $p = $in->{input_0};
  croak "Input 'input_0' must be a PDL ndarray"
    unless blessed($p) && $p->isa('PDL');

  my $tname = $p->type->ioname;
  my $code  = $PDL_TO_CODE{$tname};
  if (!defined $code) {
    $p    = float($p);
    $code = 0;
  }
  my $phys = $p->make_physical;
  my @torch_dims = reverse $phys->dims;
  my ($raw, $ocode, $odims) = _xs_forward_typed(
    $self->{_ptr}, ${ $phys->get_dataref }, $code, \@torch_dims
  );
  my $otype = ($CODE_TO_PDL{$ocode} || $CODE_TO_PDL{0})->();
  my @pdl_dims = reverse @$odims;
  my $out = zeroes($otype, @pdl_dims);
  ${ $out->get_dataref } = $raw;
  $out->upd_data;
  return { output_0 => $out };
}

sub predict {
  my ($self, $input, $out_buf) = @_;
  my $res = $self->run({ input_0 => $input });
  my $out = $res->{output_0};
  if (defined $out_buf) {
    $out_buf .= $out;
    $out = $out_buf;
  }
  return wantarray ? ($out) : $out;
}

sub DESTROY {
  my ($self) = @_;
  _xs_free($self->{_ptr}) if $self->{_ptr};
  $self->{_ptr} = 0;
}

sub CLONE_SKIP { 1 }

1;

__END__

=head1 NAME

PDL::ML::Engine::LibTorch - PyTorch / LibTorch C++ tensor and inference engine for PDL ndarrays

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
