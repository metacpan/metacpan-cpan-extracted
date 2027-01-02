package PDL::ML::Serve::Schema;

use 5.016;
use strict;
use warnings;
use B ();
use Carp qw(croak);
use JSON::PP ();

our $VERSION = '0.018';

my %OPENAPI_TYPE_MAP = (
  OBJECT  => 'object',
  ARRAY   => 'array',
  STRING  => 'string',
  NUMBER  => 'number',
  INTEGER => 'integer',
  BOOLEAN => 'boolean',
  NULL    => 'null',
);

sub new {
  my ($class, %args) = @_;
  my $schema    = $args{schema};
  my $max_depth = exists $args{max_depth} ? $args{max_depth} : 32;
  croak 'schema hashref is required' unless ref($schema) eq 'HASH';
  my $norm = _normalize_schema($schema, 0, $max_depth);
  return bless {
    schema    => $norm,
    max_depth => $max_depth,
  }, $class;
}

sub schema {
  my ($self) = @_;
  return $self->{schema};
}

sub _normalize_schema {
  my ($s, $depth, $max_depth) = @_;
  croak "Schema exceeds max_depth ($max_depth)" if $depth > $max_depth;
  croak 'Schema node must be a hashref' unless ref($s) eq 'HASH';

  my %out = %{$s};
  if (defined $out{type}) {
    if (ref($out{type}) eq 'ARRAY') {
      $out{type} = [ map { $OPENAPI_TYPE_MAP{ uc($_) } // lc($_) } @{ $out{type} } ];
    } else {
      $out{type} = $OPENAPI_TYPE_MAP{ uc($out{type}) } // lc($out{type});
    }
  }
  if ($out{nullable}) {
    delete $out{nullable};
    if (defined $out{type}) {
      my @types = ref($out{type}) eq 'ARRAY' ? @{ $out{type} } : ($out{type});
      push @types, 'null' unless grep { $_ eq 'null' } @types;
      $out{type} = \@types;
    }
  }
  if (ref($out{properties}) eq 'HASH') {
    my %props;
    for my $k (keys %{ $out{properties} }) {
      $props{$k} = _normalize_schema($out{properties}{$k}, $depth + 1, $max_depth);
    }
    $out{properties} = \%props;
  }
  if (ref($out{items}) eq 'HASH') {
    $out{items} = _normalize_schema($out{items}, $depth + 1, $max_depth);
  }
  return \%out;
}

sub _is_number_sv {
  my ($val) = @_;
  return 0 if !defined($val) || ref($val);
  my $flags = B::svref_2object(\$val)->FLAGS;
  my $is_num = ($flags & (B::SVf_IOK() | B::SVf_NOK())) && !($flags & B::SVf_POK());
  return 0 unless $is_num;
  # Reject NaN / Inf
  return 0 if $val != $val || $val == 9**9**9 || $val == -9**9**9;
  return 1;
}

sub _is_string_sv {
  my ($val) = @_;
  return 0 if !defined($val) || ref($val);
  my $flags = B::svref_2object(\$val)->FLAGS;
  return ($flags & B::SVf_POK()) ? 1 : 0;
}

sub _value_matches_type {
  my ($val, $type) = @_;
  return !defined($val) ? 1 : 0 if $type eq 'null';
  return 0 unless defined $val;

  if (JSON::PP::is_bool($val)) {
    return $type eq 'boolean' ? 1 : 0;
  }
  return 0 if $type eq 'boolean';

  if ($type eq 'object') {
    return ref($val) eq 'HASH' ? 1 : 0;
  }
  if ($type eq 'array') {
    return ref($val) eq 'ARRAY' ? 1 : 0;
  }
  if ($type eq 'string') {
    return _is_string_sv($val);
  }
  if ($type eq 'number') {
    return _is_number_sv($val);
  }
  if ($type eq 'integer') {
    return 0 unless _is_number_sv($val);
    return ($val == int($val)) ? 1 : 0;
  }
  return 0;
}

sub _validate_node {
  my ($self, $val, $schema, $path, $depth) = @_;
  if ($depth > $self->{max_depth}) {
    return (0, "$path: exceeds max_depth ($self->{max_depth})");
  }

  if (defined $schema->{type}) {
    my @types = ref($schema->{type}) eq 'ARRAY' ? @{ $schema->{type} } : ($schema->{type});
    my $matched = 0;
    for my $t (@types) {
      if (_value_matches_type($val, $t)) {
        $matched = 1;
        last;
      }
    }
    if (!$matched) {
      return (0, "$path: value does not match type " . join('|', @types));
    }
  }

  if (ref($schema->{enum}) eq 'ARRAY') {
    my $found = 0;
    for my $e (@{ $schema->{enum} }) {
      if (!defined($val) && !defined($e)) {
        $found = 1;
        last;
      }
      next unless defined($val) && defined($e);
      if (JSON::PP::is_bool($val) && JSON::PP::is_bool($e)) {
        $found = 1 if ($val ? 1 : 0) == ($e ? 1 : 0);
      } elsif (_is_number_sv($val) && _is_number_sv($e)) {
        $found = 1 if $val == $e;
      } elsif (!ref($val) && !ref($e) && "$val" eq "$e") {
        $found = 1;
      }
      last if $found;
    }
    return (0, "$path: value not in enum") unless $found;
  }

  if (defined($val) && !ref($val) && _is_string_sv($val)) {
    my $len = length($val);
    if (defined $schema->{minLength} && $len < $schema->{minLength}) {
      return (0, "$path: string length $len < minLength $schema->{minLength}");
    }
    if (defined $schema->{maxLength} && $len > $schema->{maxLength}) {
      return (0, "$path: string length $len > maxLength $schema->{maxLength}");
    }
  }

  if (defined($val) && !ref($val) && _is_number_sv($val)) {
    if (defined $schema->{minimum} && $val < $schema->{minimum}) {
      return (0, "$path: value $val < minimum $schema->{minimum}");
    }
    if (defined $schema->{maximum} && $val > $schema->{maximum}) {
      return (0, "$path: value $val > maximum $schema->{maximum}");
    }
  }

  if (ref($val) eq 'HASH') {
    if (ref($schema->{required}) eq 'ARRAY') {
      for my $req (@{ $schema->{required} }) {
        if (!exists $val->{$req}) {
          return (0, "$path: missing required property '$req'");
        }
      }
    }
    my $props = ref($schema->{properties}) eq 'HASH' ? $schema->{properties} : {};
    if (exists $schema->{additionalProperties} && !$schema->{additionalProperties}) {
      for my $k (sort keys %{$val}) {
        if (!exists $props->{$k}) {
          return (0, "$path: additional property '$k' is not allowed");
        }
      }
    }
    for my $k (sort keys %{$props}) {
      next unless exists $val->{$k};
      my ($ok, $err) = $self->_validate_node($val->{$k}, $props->{$k}, "$path.$k", $depth + 1);
      return (0, $err) unless $ok;
    }
  }

  if (ref($val) eq 'ARRAY' && ref($schema->{items}) eq 'HASH') {
    for my $i (0 .. $#{$val}) {
      my ($ok, $err) = $self->_validate_node($val->[$i], $schema->{items}, "${path}[$i]", $depth + 1);
      return (0, $err) unless $ok;
    }
  }

  return (1, undef);
}

sub validate {
  my ($self, $data) = @_;
  return $self->_validate_node($data, $self->{schema}, '$', 0);
}

1;

__END__

=head1 NAME

PDL::ML::Serve::Schema - Pure-Perl JSON Schema subset validator for PDL::ML::Serve

=head1 SYNOPSIS

    use PDL::ML::Serve::Schema;

    my $v = PDL::ML::Serve::Schema->new(
      schema => {
        type       => 'object',
        required   => [ 'label', 'score' ],
        properties => {
          label => { type => 'string', enum => [ 'pos', 'neg' ] },
          score => { type => 'number', minimum => 0, maximum => 1 },
        },
        additionalProperties => 0,
      },
    );
    my ($ok, $err) = $v->validate({ label => 'pos', score => 0.92 });

=head1 DESCRIPTION

Validates decoded JSON payloads against a JSON Schema subset (C<type>,
C<required>, C<properties>, C<items>, C<enum>, C<additionalProperties>,
C<minimum>, C<maximum>, C<minLength>, C<maxLength>), with automatic
normalization of Gemini OpenAPI 3.0 uppercase types and C<nullable>.

=head1 METHODS

=head2 new

=for ref
<<<<<<< HEAD

Compiles and normalizes a schema hashref.

Compiles and normalizes a schema hashref.
=======
>>>>>>> upstream/main

Make a validator from a schema.

<<<<<<< HEAD
=for ref

Returns C<(1, undef)> on success or C<(0, $error_message)> on failure.

Returns C<(1, undef)> on success or C<(0, $error_message)> on failure.
=======
=for usage

    my $v = PDL::ML::Serve::Schema->new(schema => \%schema, max_depth => 32);

The schema is copied and normalized: type names become lower case, and
C<nullable> becomes the additional type C<null>. Keywords that are not in the
list above are kept but not checked. C<max_depth> limits the nesting of the
schema and of the data, and is 32 by default.

Dies if the schema or one of its properties is not a hashref, or if it is nested
too deeply.

=head2 schema

=for ref

Return the normalized schema.

=for usage

    my $schema = $v->schema;

This is the hashref that the validator uses, not a copy.

=head2 validate

=for ref

Check decoded JSON data against the schema.

=for usage

    my ($ok, $error) = $v->validate($data);

Returns C<(1, undef)> if the data matches, or 0 and a message about the first
problem, which starts with its place, such as C<$.items[2]>. Strings and numbers
are different: C<"1"> is not a number. C<undef> is C<null>, and booleans must be
those of L<JSON::PP>. A number without a fraction, such as 3.0, is an integer.
>>>>>>> upstream/main

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Google LLC and contributors. Same terms as Perl itself.

=cut
