package PDL::IO::ONNX;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use Exporter qw(import);
use PDL::LiteF;

our $VERSION   = '0.013';
our @EXPORT_OK = qw(ronnx wonnx);

# Minimal Protobuf wire-format encoder/decoder for ONNX ModelProto / GraphProto / TensorProto
sub _enc_varint {
  my ($n) = @_;
  my $out = '';
  while ($n >= 0x80) {
    $out .= chr(($n & 0x7F) | 0x80);
    $n >>= 7;
  }
  return $out . chr($n & 0x7F);
}

sub _dec_varint {
  my ($buf, $pos_ref) = @_;
  my ($val, $shift) = (0, 0);
  while (1) {
    croak 'Truncated varint' if $$pos_ref >= length($$buf);
    my $b = ord(substr($$buf, $$pos_ref++, 1));
    $val |= ($b & 0x7F) << $shift;
    last unless $b & 0x80;
    $shift += 7;
  }
  return $val;
}

sub _enc_tag { _enc_varint(($_[0] << 3) | $_[1]) }
sub _enc_str { _enc_tag($_[0], 2) . _enc_varint(length($_[1])) . $_[1] }
sub _enc_int { _enc_tag($_[0], 0) . _enc_varint($_[1]) }

sub _parse_fields {
  my ($buf) = @_;
  my $pos = 0;
  my $len = length($buf);
  my @fields;
  while ($pos < $len) {
    my $tag   = _dec_varint(\$buf, \$pos);
    my $fnum  = $tag >> 3;
    my $wtype = $tag & 0x7;
    if ($wtype == 0) {
      push @fields, [ $fnum, 0, _dec_varint(\$buf, \$pos) ];
    } elsif ($wtype == 2) {
      my $slen = _dec_varint(\$buf, \$pos);
      push @fields, [ $fnum, 2, substr($buf, $pos, $slen) ];
      $pos += $slen;
    } elsif ($wtype == 5) {
      push @fields, [ $fnum, 5, substr($buf, $pos, 4) ];
      $pos += 4;
    } elsif ($wtype == 1) {
      push @fields, [ $fnum, 1, substr($buf, $pos, 8) ];
      $pos += 8;
    } else {
      croak "Unsupported protobuf wire type $wtype";
    }
  }
  return \@fields;
}

sub _decode_tensor {
  my ($bytes) = @_;
  my (%t, @dims);
  for my $f (@{ _parse_fields($bytes) }) {
    my ($fn, $wt, $val) = @$f;
    if    ($fn == 1 && $wt == 0) { push @dims, $val }
    elsif ($fn == 1 && $wt == 2) {
      my $p = 0;
      while ($p < length($val)) { push @dims, _dec_varint(\$val, \$p) }
    }
    elsif ($fn == 2) { $t{data_type} = $val }
    elsif ($fn == 8) { $t{name}      = $val }
    elsif ($fn == 9) { $t{raw_data}  = $val }
  }
  if (defined $t{raw_data} && ($t{data_type} || 0) == 1) {
    my @floats = unpack('f<*', $t{raw_data});
    $t{pdl} = @dims ? float(\@floats)->reshape(reverse @dims) : float(\@floats);
  }
  $t{dims} = \@dims;
  return \%t;
}

sub ronnx {
  my ($path) = @_;
  open my $fh, '<:raw', $path or croak "Cannot open $path: $!";
  my $buf = do { local $/; <$fh> };
  close $fh;

  my %model = (nodes => [], initializers => {});
  for my $f (@{ _parse_fields($buf) }) {
    my ($fn, $wt, $val) = @$f;
    if    ($fn == 1) { $model{ir_version}    = $val }
    elsif ($fn == 2) { $model{producer_name} = $val }
    elsif ($fn == 7) {
      for my $gf (@{ _parse_fields($val) }) {
        my ($gfn, $gwt, $gval) = @$gf;
        if    ($gfn == 2) { $model{graph_name} = $gval }
        elsif ($gfn == 1) {
          my %node;
          for my $nf (@{ _parse_fields($gval) }) {
            my ($nfn, undef, $nval) = @$nf;
            push @{ $node{input} },  $nval if $nfn == 1;
            push @{ $node{output} }, $nval if $nfn == 2;
            $node{name}    = $nval if $nfn == 3;
            $node{op_type} = $nval if $nfn == 4;
          }
          push @{ $model{nodes} }, \%node;
        }
        elsif ($gfn == 5) {
          my $t = _decode_tensor($gval);
          $model{initializers}{ $t->{name} || '' } = $t->{pdl} // $t;
        }
      }
    }
  }
  return \%model;
}

sub wonnx {
  my ($path, $spec) = @_;
  my $graph = '';
  $graph .= _enc_str(2, $spec->{graph_name} || 'pdl_graph');
  for my $n (@{ $spec->{nodes} || [] }) {
    my $nb = '';
    $nb .= _enc_str(1, $_) for @{ $n->{input}  || [] };
    $nb .= _enc_str(2, $_) for @{ $n->{output} || [] };
    $nb .= _enc_str(3, $n->{name})    if defined $n->{name};
    $nb .= _enc_str(4, $n->{op_type}) if defined $n->{op_type};
    $graph .= _enc_str(1, $nb);
  }
  for my $name (sort keys %{ $spec->{initializers} || {} }) {
    my $p = float($spec->{initializers}{$name})->sever;
    my $tb = '';
    for my $d (reverse $p->dims) { $tb .= _enc_int(1, $d) }
    $tb .= _enc_int(2, 1); # FLOAT
    $tb .= _enc_str(8, $name);
    $tb .= _enc_str(9, pack('f<*', $p->flat->list));
    $graph .= _enc_str(5, $tb);
  }
  my $model = _enc_int(1, $spec->{ir_version} || 8)
            . _enc_str(2, $spec->{producer_name} || 'PDL::IO::ONNX')
            . _enc_str(7, $graph);

  open my $fh, '>:raw', $path or croak "Cannot write $path: $!";
  print {$fh} $model;
  close $fh;
  return 1;
}

1;

__END__

=head1 NAME

PDL::IO::ONNX - Read, inspect, and rewrite ONNX protobuf model graphs with PDL ndarrays

=head1 SYNOPSIS

    use PDL;
    use PDL::IO::ONNX qw(ronnx wonnx);

    wonnx('tiny.onnx', {
      graph_name   => 'add_graph',
      nodes        => [ { op_type => 'Add', input => ['x', 'w'], output => ['y'] } ],
      initializers => { w => float([1, 2, 3]) },
    });
    my $m = ronnx('tiny.onnx');

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC.
This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
