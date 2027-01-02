package PDL::IO::ONNX;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use Exporter qw(import);
use PDL::LiteF;

our $VERSION   = '0.017';
our @EXPORT_OK = qw(ronnx wonnx);

# Minimal Protobuf wire-format encoder/decoder for ONNX ModelProto / GraphProto / TensorProto
my %ELEM_TYPE = (
  float    => 1,  uint8  => 2,  int8   => 3,  uint16 => 4,  int16 => 5,
  int32    => 6,  int64  => 7,  string => 8,  bool   => 9,  float16 => 10,
  double   => 11, uint32 => 12, uint64 => 13, bfloat16 => 16,
);

my %ATTR_TYPE = (
  float   => 1,
  int     => 2,
  string  => 3,
  floats  => 6,
  ints    => 7,
  strings => 8,
);

my %ATTR_TYPE_NAME = reverse %ATTR_TYPE;

sub _enc_varint {
  my ($n) = @_;
  # Protobuf int64 negative values are 64-bit two's complement unsigned varints
  my $u = ($n < 0) ? unpack('Q', pack('q', $n)) : int($n);
  my $out = '';
  while ($u >= 0x80) {
    $out .= chr(($u & 0x7F) | 0x80);
    $u >>= 7;
  }
  return $out . chr($u & 0x7F);
}

sub _dec_sint64 {
  my ($u) = @_;
  return unpack('q', pack('Q', $u));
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

sub _enc_tag   { _enc_varint(($_[0] << 3) | $_[1]) }
sub _enc_str   { _enc_tag($_[0], 2) . _enc_varint(length($_[1])) . $_[1] }
sub _enc_int   { _enc_tag($_[0], 0) . _enc_varint($_[1]) }
sub _enc_float { _enc_tag($_[0], 5) . pack('f<', $_[1]) }

sub _enc_value_info {
  my ($vi) = @_;
  croak 'Graph input/output entry must be a hashref with a name'
    unless ref($vi) eq 'HASH' && defined $vi->{name};
  my $et = $vi->{elem_type} // $vi->{type} // 1;
  if ($et !~ /^\d+$/) {
    $et = $ELEM_TYPE{ lc $et } // croak "Unknown ONNX elem_type '$et'";
  }
  my $shape_bytes = '';
  for my $d (@{ $vi->{shape} || [] }) {
    if (defined $d && $d =~ /^-?\d+$/) {
      $shape_bytes .= _enc_str(1, _enc_int(1, $d));
    } elsif (defined $d && length $d) {
      $shape_bytes .= _enc_str(1, _enc_str(2, "$d"));
    } else {
      $shape_bytes .= _enc_str(1, '');
    }
  }
  my $tensor_type = _enc_int(1, $et) . (length($shape_bytes) ? _enc_str(2, $shape_bytes) : '');
  my $type_proto  = _enc_str(1, $tensor_type);
  return _enc_str(1, $vi->{name}) . _enc_str(2, $type_proto);
}

sub _dec_value_info {
  my ($bytes) = @_;
  my %vi = (shape => []);
  for my $f (@{ _parse_fields($bytes) }) {
    my ($fn, undef, $val) = @$f;
    if ($fn == 1) {
      $vi{name} = $val;
    } elsif ($fn == 2) {
      for my $tf (@{ _parse_fields($val) }) {
        next unless $tf->[0] == 1; # tensor_type
        for my $ttf (@{ _parse_fields($tf->[2]) }) {
          if ($ttf->[0] == 1) {
            $vi{elem_type} = $ttf->[2];
          } elsif ($ttf->[0] == 2) {
            for my $df (@{ _parse_fields($ttf->[2]) }) {
              next unless $df->[0] == 1;
              my $dim;
              for my $ddf (@{ _parse_fields($df->[2]) }) {
                $dim = $ddf->[2] if $ddf->[0] == 1 || $ddf->[0] == 2;
              }
              push @{ $vi{shape} }, $dim;
            }
          }
        }
      }
    }
  }
  return \%vi;
}

sub _enc_attribute {
  my ($name, $spec) = @_;
  my ($type, $val);
  if (ref($spec) eq 'HASH') {
    $type = lc($spec->{type} // croak "Attribute '$name' hashref requires 'type'");
    $val  = $spec->{value};
  } elsif (ref($spec) eq 'ARRAY') {
    if (!@$spec || (defined $spec->[0] && $spec->[0] =~ /^-?\d+$/)) {
      $type = 'ints';
    } elsif (defined $spec->[0] && $spec->[0] =~ /^-?(?:\d+\.\d*|\.\d+)(?:[eE][+-]?\d+)?$/) {
      $type = 'floats';
    } else {
      $type = 'strings';
    }
    $val = $spec;
  } elsif (defined $spec && $spec =~ /^-?\d+$/) {
    $type = 'int';
    $val  = $spec;
  } elsif (defined $spec && $spec =~ /^-?(?:\d+\.\d*|\.\d+)(?:[eE][+-]?\d+)?$/) {
    $type = 'float';
    $val  = $spec;
  } else {
    $type = 'string';
    $val  = defined($spec) ? "$spec" : '';
  }

  my $tcode = $ATTR_TYPE{$type} // croak "Unsupported ONNX attribute type '$type' for '$name'";
  my $ab = _enc_str(1, $name) . _enc_int(20, $tcode);
  if    ($type eq 'float')   { $ab .= _enc_float(2, $val) }
  elsif ($type eq 'int')     { $ab .= _enc_int(3, $val) }
  elsif ($type eq 'string')  { $ab .= _enc_str(4, $val) }
  elsif ($type eq 'floats')  { $ab .= _enc_float(7, $_) for @$val }
  elsif ($type eq 'ints')    { $ab .= _enc_int(8, $_)   for @$val }
  elsif ($type eq 'strings') { $ab .= _enc_str(9, $_)   for @$val }
  return $ab;
}

sub _dec_attribute {
  my ($bytes) = @_;
  my ($name, $tcode, $val);
  my (@floats, @ints, @strings);
  for my $f (@{ _parse_fields($bytes) }) {
    my ($fn, $wt, $v) = @$f;
    if    ($fn == 1)  { $name  = $v }
    elsif ($fn == 2)  { $val   = unpack('f<', $v) }
    elsif ($fn == 3)  { $val   = _dec_sint64($v) }
    elsif ($fn == 4)  { $val   = $v }
    elsif ($fn == 7 && $wt == 5) { push @floats, unpack('f<', $v) }
    elsif ($fn == 7 && $wt == 2) { push @floats, unpack('f<*', $v) }
    elsif ($fn == 8 && $wt == 0) { push @ints, _dec_sint64($v) }
    elsif ($fn == 8 && $wt == 2) {
      my $p = 0;
      while ($p < length($v)) { push @ints, _dec_sint64(_dec_varint(\$v, \$p)) }
    }
    elsif ($fn == 9)  { push @strings, $v }
    elsif ($fn == 20) { $tcode = $v }
  }
  my $tname = $ATTR_TYPE_NAME{ $tcode // 0 };
  if    (($tname // '') eq 'floats')  { $val = \@floats }
  elsif (($tname // '') eq 'ints')    { $val = \@ints }
  elsif (($tname // '') eq 'strings') { $val = \@strings }
  return ($name, defined $tname ? { type => $tname, value => $val } : $val);
}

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

  my %model = (
    nodes          => [],
    initializers   => {},
    inputs         => [],
    outputs        => [],
    opset_import   => [],
    metadata_props => {},
  );
  for my $f (@{ _parse_fields($buf) }) {
    my ($fn, $wt, $val) = @$f;
    if    ($fn == 1)  { $model{ir_version}    = $val }
    elsif ($fn == 2)  { $model{producer_name} = $val }
    elsif ($fn == 8)  {
      my %op = (domain => '', version => 0);
      for my $of (@{ _parse_fields($val) }) {
        $op{domain}  = $of->[2] if $of->[0] == 1;
        $op{version} = $of->[2] if $of->[0] == 2;
      }
      push @{ $model{opset_import} }, \%op;
    }
    elsif ($fn == 14) {
      my ($mk, $mv) = ('', '');
      for my $mf (@{ _parse_fields($val) }) {
        $mk = $mf->[2] if $mf->[0] == 1;
        $mv = $mf->[2] if $mf->[0] == 2;
      }
      $model{metadata_props}{$mk} = $mv if length $mk;
    }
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
            if ($nfn == 5) {
              my ($aname, $aval) = _dec_attribute($nval);
              $node{attributes}{$aname} = $aval if defined $aname;
            }
          }
          push @{ $model{nodes} }, \%node;
        }
        elsif ($gfn == 5) {
          my $t = _decode_tensor($gval);
          my $tname = $t->{name} || '';
          $model{initializers}{$tname} = $t->{pdl} // $t;
        }
        elsif ($gfn == 11) {
          push @{ $model{inputs} }, _dec_value_info($gval);
        }
        elsif ($gfn == 12) {
          push @{ $model{outputs} }, _dec_value_info($gval);
        }
      }
    }
  }
  # Attach final metadata_props + ir_version + producer_name to all initializer ndarrays
  my %common_meta = (
    %{ $model{metadata_props} },
    (defined $model{ir_version}    ? (ir_version    => $model{ir_version})    : ()),
    (defined $model{producer_name} ? (producer_name => $model{producer_name}) : ()),
  );
  for my $tname (keys %{ $model{initializers} }) {
    my $pdl = $model{initializers}{$tname};
    if (ref($pdl) && eval { $pdl->isa('PDL') }) {
      $pdl->sethdr({
        name   => $tname,
        format => 'onnx',
        meta   => { %common_meta },
      });
    }
  }
  return \%model;
}

sub wonnx {
  my ($path, $spec) = @_;
  my %explicit_props = (ref($spec->{metadata_props}) eq 'HASH') ? %{ $spec->{metadata_props} } : ();
  my (%harvested_props, %prop_source);

  my $graph = '';
  $graph .= _enc_str(2, $spec->{graph_name} || 'pdl_graph');
  for my $n (@{ $spec->{nodes} || [] }) {
    my $nb = '';
    $nb .= _enc_str(1, $_) for @{ $n->{input}  || [] };
    $nb .= _enc_str(2, $_) for @{ $n->{output} || [] };
    $nb .= _enc_str(3, $n->{name})    if defined $n->{name};
    $nb .= _enc_str(4, $n->{op_type}) if defined $n->{op_type};
    if (ref($n->{attributes}) eq 'HASH') {
      for my $ak (sort keys %{ $n->{attributes} }) {
        $nb .= _enc_str(5, _enc_attribute($ak, $n->{attributes}{$ak}));
      }
    }
    $graph .= _enc_str(1, $nb);
  }
  for my $name (sort keys %{ $spec->{initializers} || {} }) {
    my $raw_pdl = $spec->{initializers}{$name};
    my $hdr = (ref($raw_pdl) && eval { $raw_pdl->isa('PDL') }) ? $raw_pdl->gethdr : undef;
    if (ref($hdr) eq 'HASH' && ref($hdr->{meta}) eq 'HASH') {
      for my $k (sort keys %{ $hdr->{meta} }) {
        next if $k eq 'ir_version' || $k eq 'producer_name' || exists $explicit_props{$k};
        my $v = $hdr->{meta}{$k};
        croak "Metadata key '$k' on ndarray '$name' must be a scalar" if ref($v);
        my $str = defined($v) ? "$v" : '';
        if (exists $harvested_props{$k} && $harvested_props{$k} ne $str) {
          croak "Conflicting metadata for key '$k' between '$prop_source{$k}' and '$name'";
        }
        $harvested_props{$k} = $str;
        $prop_source{$k}     = $name;
      }
    }
    my $p = float($raw_pdl)->sever;
    my $tb = '';
    for my $d (reverse $p->dims) { $tb .= _enc_int(1, $d) }
    $tb .= _enc_int(2, 1); # FLOAT
    $tb .= _enc_str(8, $name);
    $tb .= _enc_str(9, pack('f<*', $p->flat->list));
    $graph .= _enc_str(5, $tb);
  }
  for my $vi (@{ $spec->{inputs} || [] }) {
    $graph .= _enc_str(11, _enc_value_info($vi));
  }
  for my $vi (@{ $spec->{outputs} || [] }) {
    $graph .= _enc_str(12, _enc_value_info($vi));
  }
  my %merged_props = %harvested_props;
  for my $k (sort keys %explicit_props) {
    my $v = $explicit_props{$k};
    croak "Metadata key '$k' must be a scalar" if ref($v);
    $merged_props{$k} = defined($v) ? "$v" : '';
  }
  my $model = _enc_int(1, $spec->{ir_version} || 8)
            . _enc_str(2, $spec->{producer_name} || 'PDL::IO::ONNX')
            . _enc_str(7, $graph);
  my $opsets = $spec->{opset_import} || [ { domain => '', version => 17 } ];
  for my $op (@$opsets) {
    my $ob = '';
    $ob .= _enc_str(1, $op->{domain})  if defined $op->{domain} && length $op->{domain};
    $ob .= _enc_int(2, $op->{version}) if defined $op->{version};
    $model .= _enc_str(8, $ob);
  }
  for my $k (sort keys %merged_props) {
    $model .= _enc_str(14, _enc_str(1, $k) . _enc_str(2, $merged_props{$k}));
  }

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

=head1 FUNCTIONS

=head2 ronnx

=for ref

C<ronnx> in L<PDL::IO::ONNX> (Read, inspect, and rewrite ONNX protobuf model graphs with PDL ndarrays).

=head2 wonnx

=for ref

C<wonnx> in L<PDL::IO::ONNX> (Read, inspect, and rewrite ONNX protobuf model graphs with PDL ndarrays).

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC.
This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
