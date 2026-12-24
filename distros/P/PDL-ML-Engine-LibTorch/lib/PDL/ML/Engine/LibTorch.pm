package PDL::ML::Engine::LibTorch;

use 5.016;
use strict;
use warnings;
use Carp         qw(croak);
use Scalar::Util qw(blessed);
use PDL::LiteF;
use XSLoader;

our $VERSION = '0.017';

BEGIN {
  if ($^O eq 'MSWin32') {
    # Preload LibTorch's MSVC runtime DLLs and our extern "C" MSVC bridge DLL
    # before XSLoader loads the MinGW-built LibTorch.xs.dll.
    if (eval { require DynaLoader; require File::Spec; 1 }) {
      my @torch_dirs;
      if (eval { require Alien::LibTorch; 1 }) {
        my $libs = Alien::LibTorch->libs // '';
        for my $d ($libs =~ /-L(\S+)/g) {
          $d =~ s/\A"(.*)"\z/$1/;
          push @torch_dirs, $d if -d $d;
        }
      }
      push @torch_dirs, File::Spec->catdir($ENV{LIBTORCH_DIR}, 'lib')
        if $ENV{LIBTORCH_DIR} && -d File::Spec->catdir($ENV{LIBTORCH_DIR}, 'lib');
      for my $td (@torch_dirs) {
        if (CORE::index(lc($ENV{PATH} // ''), lc($td)) < 0) {
          $ENV{PATH} = $td . ';' . ($ENV{PATH} // '');
        }
        for my $dll (qw(c10.dll torch_cpu.dll c10_cuda.dll torch_cuda.dll torch.dll)) {
          my $p = File::Spec->catfile($td, $dll);
          DynaLoader::dl_load_file($p) if -f $p;
        }
      }
      for my $inc (@INC) {
        next if ref $inc;
        my $bridge = File::Spec->catfile(
          $inc, 'auto', 'PDL', 'ML', 'Engine', 'LibTorch', 'pdl_libtorch_bridge.dll',
        );
        if (-f $bridge) {
          DynaLoader::dl_load_file($bridge);
          last;
        }
      }
    }
  }
}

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
  my $device = 'cpu';
  if ($req eq 'auto') {
    $device = 'cuda:0' if has_cuda();
  } elsif ($req eq 'cpu') {
    $device = 'cpu';
  } elsif ($req =~ /\Acuda(?::([0-9]+))?\z/) {
    my $ord = $1 // 0;
    croak "Device '$req' is not available (CUDA not enabled in this LibTorch build)"
      unless has_cuda() && $ord == 0;
    $device = "cuda:$ord";
  } elsif ($req =~ /\Amps(?::0)?\z/) {
    croak "Device '$req' is not available (MPS not enabled in this LibTorch build)"
      unless has_mps();
    $device = 'mps:0';
  } else {
    croak "Device '$req' is not supported by PDL::ML::Engine::LibTorch";
  }

  return $class->new(model => $path, device => $device);
}

sub new {
  my ($class, %args) = @_;
  croak 'model => $path is required' unless defined $args{model};
  my $device = $args{device} // ($args{cuda} && has_cuda() ? 'cuda:0' : 'cpu');
  my $ptr = _xs_load($args{model}, $device);
  return bless {
    _ptr   => $ptr,
    model  => $args{model},
    device => $device,
  }, $class;
}

# dtype codes as in libtorch_bridge.h
my %PDL_TO_CODE = (
  long     => 3,
  longlong => 4,
  float    => 8,
  double   => 9,
);
my %CODE_TO_PDL = (
  0 => sub { PDL::byte() },
  1 => sub { PDL::byte() },
  2 => sub { PDL::sbyte() },
  3 => sub { PDL::long() },
  4 => sub { PDL::longlong() },
  8 => sub { PDL::float() },
  9 => sub { PDL::double() },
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

  # MPS has no float64
  $p = float($p) if $p->type == double && $self->device =~ /\Amps/;
  my $tname = $p->type->ioname;
  my $code  = $PDL_TO_CODE{$tname};
  if (!defined $code) {
    $p    = float($p);
    $code = $PDL_TO_CODE{float};
  }
  my $phys = $p->make_physical;
  my @torch_dims = reverse $phys->dims;
  my ($raw, $ocode, $odims) = _xs_forward_typed(
    $self->{_ptr}, ${ $phys->get_dataref }, $code, \@torch_dims
  );
  my $otype = ($CODE_TO_PDL{$ocode}
    || croak "Unexpected output dtype code $ocode from LibTorch")->();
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

PDL::ML::Engine::LibTorch - PyTorch / LibTorch C++ ndarray and inference engine for PDL ndarrays

=head1 DEVICES

  my $model = PDL::ML::Engine::LibTorch->load('model.pt', device => 'mps');

C<load> takes C<< device => >> C<'cpu'>, C<'cuda'> (or C<'cuda:0'>), C<'mps'>
(or C<'mps:0'>, the GPU on Apple Silicon), or C<'auto'> (the default: CUDA if
available, otherwise the CPU). MPS is used only when asked for by name.

MPS has no float64. C<double> input is converted to C<float> before it is sent
to an MPS model, and a model with float64 parameters cannot be loaded there.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
