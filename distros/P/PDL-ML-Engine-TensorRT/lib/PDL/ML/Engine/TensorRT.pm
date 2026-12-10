package PDL::ML::Engine::TensorRT;

use 5.016;
use strict;
use warnings;
use Carp         qw(croak);
use Scalar::Util qw(blessed);
use PDL::LiteF;
use XSLoader;

our $VERSION = '0.014';
XSLoader::load('PDL::ML::Engine::TensorRT', $VERSION);

sub engine_name       { return 'tensorrt'; }
sub backend_version   { return $VERSION; }
sub available_devices { return ('cuda'); }
sub integer_type      { return PDL::long(); }

sub _code_to_pdl_type {
  my ($code) = @_;
  return PDL::float()    if $code == 1;
  return PDL::long()     if $code == 2;
  return PDL::longlong() if $code == 3;
  return PDL::sbyte()    if $code == 4;
  return PDL::byte()     if $code == 5 || $code == 6;
  return PDL::float();
}

sub _convert_to_type {
  my ($pdl, $type) = @_;
  return $pdl->convert($type)->sever;
}

sub load {
  my ($class, $path, %opts) = @_;
  croak 'Usage: PDL::ML::Engine::TensorRT->load($path, %opts)'
    unless defined $path && length $path;

  my $req = $opts{device} // 'auto';
  my ($device, $dev_id);
  if ($req eq 'auto' || $req eq 'cuda') {
    $device = 'cuda:0';
    $dev_id = 0;
  } elsif ($req =~ /\Acuda:([0-9]+)\z/) {
    $device = "cuda:$1";
    $dev_id = int($1);
  } else {
    croak "Device '$req' is not available on PDL::ML::Engine::TensorRT (available: cuda)";
  }

  _xs_set_device($dev_id) if $dev_id > 0;
  my $self = $class->new(engine => $path);
  $self->{device}    = $device;
  $self->{out_nelem} = $opts{out_nelem} if defined $opts{out_nelem};
  return $self;
}

sub new {
  my ($class, %args) = @_;
  croak 'engine => $path is required' unless defined $args{engine};
  my $ptr = _xs_load($args{engine});
  return bless { _ptr => $ptr, engine => $args{engine}, device => 'cuda:0' }, $class;
}

sub device { return $_[0]->{device} // 'cuda:0'; }

sub _io_meta {
  my ($self) = @_;
  return $self->{_io_meta} if $self->{_io_meta};
  my $raw = _xs_io_info($self->{_ptr});
  my (@inputs, @outputs);
  for my $spec (@{ $raw->{inputs} // [] }) {
    push @inputs, {
      name       => $spec->{name},
      dims       => [ reverse @{ $spec->{dims} } ],
      trt_dims   => [ @{ $spec->{dims} } ],
      type       => _code_to_pdl_type($spec->{dtype_code}),
      dtype_code => $spec->{dtype_code},
    };
  }
  for my $spec (@{ $raw->{outputs} // [] }) {
    push @outputs, {
      name       => $spec->{name},
      dims       => [ reverse @{ $spec->{dims} } ],
      trt_dims   => [ @{ $spec->{dims} } ],
      type       => _code_to_pdl_type($spec->{dtype_code}),
      dtype_code => $spec->{dtype_code},
    };
  }
  $self->{_io_meta} = { inputs => \@inputs, outputs => \@outputs };
  return $self->{_io_meta};
}

sub inputs {
  my ($self) = @_;
  my $meta = $self->_io_meta;
  return [ map { { name => $_->{name}, dims => [ @{ $_->{dims} } ], type => $_->{type} } } @{ $meta->{inputs} } ];
}

sub outputs {
  my ($self) = @_;
  my $meta = $self->_io_meta;
  return [ map { { name => $_->{name}, dims => [ @{ $_->{dims} } ], type => $_->{type} } } @{ $meta->{outputs} } ];
}

sub tensor_names {
  my ($self) = @_;
  my $meta = $self->_io_meta;
  return [ map { $_->{name} } @{ $meta->{inputs} }, @{ $meta->{outputs} } ];
}

sub run {
  my ($self, $input, $out_nelem) = @_;
  if (ref($input) eq 'HASH') {
    my $meta   = $self->_io_meta;
    my @in_sp  = @{ $meta->{inputs} };
    my @out_sp = @{ $meta->{outputs} };
    my %known  = map { $_->{name} => 1 } @in_sp;
    for my $k (keys %$input) {
      croak "Unknown input '$k'" unless $known{$k};
    }

    my (@in_names, @in_bufs);
    for my $spec (@in_sp) {
      my $name = $spec->{name};
      croak "Missing required input '$name'" unless exists $input->{$name};
      my $pdl = $input->{$name};
      croak "Input '$name' must be a PDL ndarray"
        unless blessed($pdl) && $pdl->isa('PDL');
      my $typed = _convert_to_type($pdl, $spec->{type});
      my @trt_dims = reverse $typed->dims;
      my $has_dyn = grep { $_ < 0 } @{ $spec->{trt_dims} };
      _xs_set_input_shape($self->{_ptr}, $name, \@trt_dims) if $has_dyn;
      push @in_names, $name;
      push @in_bufs,  ${ $typed->get_dataref };
    }

    my (@out_names, @out_bytes, @out_pdl_dims, @out_types);
    for my $spec (@out_sp) {
      my $name = $spec->{name};
      my $trt_dims = _xs_exec_tensor_shape($self->{_ptr}, $name);
      my @pdl_dims = reverse @$trt_dims;
      my $nelem = 1;
      $nelem *= $_ for @pdl_dims;
      my $elem_sz = PDL::Core::howbig($spec->{type});
      push @out_names,    $name;
      push @out_bytes,    $nelem * $elem_sz;
      push @out_pdl_dims, \@pdl_dims;
      push @out_types,    $spec->{type};
    }

    my $raw_outs = _xs_run_named($self->{_ptr}, \@in_names, \@in_bufs, \@out_names, \@out_bytes);
    my %result;
    for my $i (0 .. $#out_names) {
      my @dims = @{ $out_pdl_dims[$i] };
      my $out  = @dims ? zeroes($out_types[$i], @dims) : zeroes($out_types[$i]);
      ${ $out->get_dataref } = $raw_outs->[$i];
      $out->upd_data;
      $result{ $out_names[$i] } = $out;
    }
    return \%result;
  }

  my $in_pdl = $input;
  croak 'out_nelem must be a positive integer'
    unless defined $out_nelem && $out_nelem =~ /\A[1-9]\d*\z/;
  my $in_f = float($in_pdl)->sever;
  my $raw  = _xs_run_f32($self->{_ptr}, ${ $in_f->get_dataref }, $in_f->nelem, $out_nelem);
  my $out  = zeroes(float, $out_nelem);
  ${ $out->get_dataref } = $raw;
  $out->upd_data;
  return $out;
}

sub predict {
  my ($self, $input, $out_buf) = @_;
  my $meta   = $self->_io_meta;
  my @in_sp  = @{ $meta->{inputs} };
  my @out_sp = @{ $meta->{outputs} };
  croak 'predict() requires a single-input model; use run(\%inputs) instead'
    if @in_sp != 1;
  my $res = $self->run({ $in_sp[0]{name} => $input });
  my @outs = map { $res->{ $_->{name} } } @out_sp;
  if (defined $out_buf && @outs == 1) {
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

PDL::ML::Engine::TensorRT - NVIDIA TensorRT GPU inference engine for PDL ndarrays

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
