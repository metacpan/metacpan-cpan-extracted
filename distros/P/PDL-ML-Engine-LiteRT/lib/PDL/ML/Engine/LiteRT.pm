package PDL::ML::Engine::LiteRT;

use 5.016;
use strict;
use warnings;
use Carp         qw(croak);
use Scalar::Util qw(blessed);
use PDL::LiteF;
use XSLoader;

our $VERSION = '0.014';
XSLoader::load('PDL::ML::Engine::LiteRT', $VERSION);

sub engine_name     { return 'litert'; }
sub backend_version { return $VERSION; }
sub integer_type    { return PDL::long(); }

sub available_devices {
  my @devs = ('cpu');
  push @devs, 'gpu'     if _xs_has_gpu_delegate();
  push @devs, 'edgetpu' if _xs_has_edgetpu();
  return @devs;
}

sub load {
  my ($class, $path, %opts) = @_;
  croak 'Usage: PDL::ML::Engine::LiteRT->load($path, %opts)'
    unless defined $path && length $path;

  my $req = $opts{device} // 'auto';
  my $threads = $opts{threads} // 0;
  if ($req eq 'auto') {
    if (_xs_has_gpu_delegate()) {
      my $gpu_self = eval {
        $class->new(model => $path, delegate_mode => 2, threads => $threads);
      };
      if ($gpu_self) {
        $gpu_self->{device} = 'gpu:0';
        return $gpu_self;
      }
    }
    my $cpu_self = $class->new(model => $path, delegate_mode => 0, threads => $threads);
    $cpu_self->{device} = 'cpu';
    return $cpu_self;
  }

  my ($device, $delegate_mode) = ('cpu', 0);
  if ($req eq 'cpu') {
    $device        = 'cpu';
    $delegate_mode = 0;
  } elsif ($req =~ /\A(?:gpu|vulkan|opencl)(?::([0-9]+))?\z/) {
    my $ord = $1 // 0;
    $device        = "gpu:$ord";
    $delegate_mode = 2;
  } elsif ($req =~ /\Aedgetpu(?::([0-9]+))?\z/) {
    my $ord = $1 // 0;
    $device        = "edgetpu:$ord";
    $delegate_mode = 1;
  } else {
    croak "Device '$req' is not available on PDL::ML::Engine::LiteRT";
  }

  my $self = $class->new(
    model         => $path,
    delegate_mode => $delegate_mode,
    threads       => $threads,
  );
  $self->{device} = $device;
  return $self;
}

sub new {
  my ($class, %args) = @_;
  croak 'model => $path is required' unless defined $args{model};
  my $mode = defined $args{delegate_mode}
    ? int($args{delegate_mode})
    : ($args{gpu} ? 2 : ($args{edgetpu} ? 1 : 0));
  my $ptr = _xs_load($args{model}, $mode, $args{threads} || 0);
  my $dev = $mode == 2 ? 'gpu:0' : ($mode == 1 ? 'edgetpu:0' : 'cpu');
  return bless {
    _ptr   => $ptr,
    model  => $args{model},
    device => $dev,
  }, $class;
}

my %CODE_TO_PDL = (
  0 => sub { PDL::float() },
  1 => sub { PDL::double() },
  2 => sub { PDL::long() },
  3 => sub { PDL::longlong() },
  4 => sub { PDL::byte() },
  5 => sub { PDL::sbyte() },
  6 => sub { PDL::short() },
);

sub _map_io {
  my ($raw) = @_;
  return [
    map {
      my $fn = $CODE_TO_PDL{ $_->{dtype} // -1 };
      {
        name  => (length($_->{name}) ? $_->{name} : "tensor_$_->{index}"),
        dims  => $_->{dims},
        type  => ($fn ? $fn->() : undef),
        bytes => $_->{bytes},
        index => $_->{index},
      }
    } @$raw
  ];
}

sub device       { return $_[0]->{device} // 'cpu'; }
sub inputs       { return _map_io(_xs_io_info($_[0]->{_ptr}, 1)); }
sub outputs      { return _map_io(_xs_io_info($_[0]->{_ptr}, 0)); }
sub input_names  { return [ map { $_->{name} } @{ $_[0]->inputs } ]; }
sub output_names { return [ map { $_->{name} } @{ $_[0]->outputs } ]; }

sub run {
  my ($self, $input) = @_;
  if (ref($input) eq 'HASH') {
    my $ins  = $self->inputs;
    my $outs = $self->outputs;
    my %by_name = map { $_->{name} => $_ } @$ins;
    for my $spec (@$ins) {
      croak "Missing required input '$spec->{name}'" unless exists $input->{$spec->{name}};
    }
    for my $k (keys %$input) {
      croak "Unknown input '$k'" unless exists $by_name{$k};
    }
    for my $spec (@$ins) {
      my $p = $input->{$spec->{name}};
      croak "Input '$spec->{name}' must be a PDL ndarray"
        unless blessed($p) && $p->isa('PDL');
      $p = $p->convert($spec->{type}) if defined $spec->{type};
      my $phys = $p->make_physical;
      _xs_set_input_raw($self->{_ptr}, $spec->{index}, ${ $phys->get_dataref });
    }
    _xs_invoke($self->{_ptr});
    my %res;
    for my $spec (@$outs) {
      my $raw   = _xs_get_output_raw($self->{_ptr}, $spec->{index}, $spec->{bytes});
      my $otype = $spec->{type} || PDL::float();
      my $out   = zeroes($otype, @{ $spec->{dims} });
      ${ $out->get_dataref } = $raw;
      $out->upd_data;
      $res{$spec->{name}} = $out;
    }
    return \%res;
  }

  # Legacy positional single-tensor f32 run($pdl)
  my $in_f  = float($input)->sever;
  my $out_n = _xs_output_nelem($self->{_ptr}, 0);
  my $raw   = _xs_run_f32($self->{_ptr}, ${ $in_f->get_dataref }, $in_f->nelem, $out_n);
  my $out   = zeroes(float, $out_n);
  ${ $out->get_dataref } = $raw;
  $out->upd_data;
  return $out;
}

sub predict {
  my ($self, $input, $out_buf) = @_;
  my $ins = $self->inputs;
  croak 'predict() requires a single-input model; use run(\%inputs)'
    if @$ins != 1;
  my $res  = $self->run({ $ins->[0]{name} => $input });
  my @outs = map { $res->{$_->{name}} } @{ $self->outputs };
  if (defined $out_buf) {
    $out_buf .= $outs[0];
    $outs[0] = $out_buf;
  }
  return wantarray ? @outs : $outs[0];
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

PDL::ML::Engine::LiteRT - LiteRT (TensorFlow Lite) and Coral Edge TPU inference engine for PDL ndarrays

=head1 SYNOPSIS

    use PDL;
    use PDL::ML::Engine::LiteRT;
    my $eng = PDL::ML::Engine::LiteRT->new(model => 'model.tflite', threads => 4);
    my $out = $eng->run(float([1, 2, 3, 4]));

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
