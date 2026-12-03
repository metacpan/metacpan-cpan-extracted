package Vips::Image;

use strict;
use warnings;
use Scalar::Util ();

use Vips;
use Vips::Const ();
use Vips::Error;
use Vips::Operation;
use Vips::Source;
use Vips::Target;

our $VERSION = '1.00';
our @ISA = ('Vips::Object');

require XSLoader;
XSLoader::load(__PACKAGE__, $VERSION);

*_is_image = \&Vips::Operation::_is_image;

# Internal: call operation $name with the required arguments as an arrayref
# ($self is prepended when it is an object) and optional arguments as an
# arrayref of pairs or a hashref. One result is returned as is, several as
# an arrayref.
sub _call {
    my ($name, $self, $required, $optional) = @_;
    my @required = @$required;
    unshift @required, $self if ref $self;
    my $res = Vips::Operation->call($name, \@required, $optional);
    return @$res == 1 ? $res->[0] : $res;
}

# Any libvips operation is a method with flat arguments:
#   $image->resize(0.5, kernel => VIPS_KERNEL_LINEAR);
#   $image->resize(0.5, { kernel => VIPS_KERNEL_LINEAR });
#   Vips::Image->black(100, 100, bands => 3);
# The number of required arguments comes from introspection: the first
# ones are required (an object invocant is the first of them), the rest is
# name => value pairs or one hashref (required arguments are never hashes).
our $AUTOLOAD;
sub AUTOLOAD {
    my ($op_name) = $AUTOLOAD =~ /::([^:]+)$/;
    return if $op_name eq 'DESTROY';

    my $introspect = eval { Vips::Operation->introspect($op_name) }
        or Vips::Error->throw(qq{Can't locate object method "$op_name" via package "}
            . (ref $_[0] || $_[0]) . '"');

    my $code = _method($op_name, $introspect);
    no strict 'refs';
    *$AUTOLOAD = $code;
    goto &$code;
}

sub _method {
    my ($name, $introspect) = @_;
    my $input_required = $introspect->{input_required};
    my $count = @$input_required;

    return sub {
        Vips::_share_ready(@_);
        my $self = shift;
        my $prepend = ref $self && $count > 0;
        my $wanted = $prepend ? $count - 1 : $count;
        if (@_ < $wanted) {
            my @names = @$input_required[($prepend ? 1 : 0) .. $count - 1];
            Vips::Error->throw("Operation '$name' needs $wanted required argument"
                . ($wanted == 1 ? '' : 's') . " (@names), got " . scalar(@_));
        }
        my @required = splice @_, 0, $wanted;
        unshift @required, $self if $prepend;
        my $res = Vips::Operation::_run($introspect, $name, \@required, @_ ? _optional(@_) : undef);
        return @$res == 1 ? $res->[0] : $res;
    };
}

# Optional arguments after the required ones: one hashref or name => value
# pairs (checked by Vips::Operation->call).
sub _optional {
    return undef unless @_;
    return @_ == 1 && ref $_[0] eq 'HASH' ? $_[0] : [@_];
}

########################################################################
# Loading and saving

# Loader / saver lookup: the operation name, or a Vips::Error with the
# libvips message; with $noerror, undef and no error.
my %FIND = (
    load        => [ \&Vips::Operation::_foreign_find_load,         'loader for file %s' ],
    load_buffer => [ \&Vips::Operation::_foreign_find_load_buffer,  'loader for buffer' ],
    load_source => [ \&Vips::Operation::_foreign_find_load_source,  'loader for source' ],
    save        => [ \&Vips::Operation::_foreign_find_save,         'saver for file %s' ],
    save_target => [ \&Vips::Operation::_foreign_find_save_target,  'target saver for %s' ],
    save_buffer => [ \&Vips::Operation::_foreign_find_save_buffer,  'buffer saver for %s' ],
);

sub _find {
    my ($kind, $arg, $noerror) = @_;
    my ($find, $what) = @{ $FIND{$kind} };
    return $find->($arg, 1) if $noerror;
    my $op_name = $find->($arg);
    return $op_name if defined $op_name;
    $what =~ s/%s/$arg/;
    Vips::Error->throw("Can't find $what", Vips::_take_error());
}

sub _check_object {
    my ($method, $self) = @_;
    Vips::Error->throw("$method must be called on an image") unless ref $self;
}

sub new_from_file {
    my ($class, $file, @optional) = @_;
    my ($filename, $option_string) = Vips::Operation::_filename_split($file);
    return Vips::Operation->call(_find(load => $filename), [$filename],
        \@optional, $option_string)->[0];
}

sub new_from_buffer {
    Vips::_share_ready($_[1]);
    my ($class, $data, $option_string, @optional) = @_;
    Vips::Error->throw("new_from_buffer: no data") unless defined $data && length $data;
    return Vips::Operation->call(_find(load_buffer => $data), [$data],
        \@optional, $option_string)->[0];
}

sub new_from_source {
    my ($class, $source, $option_string, @optional) = @_;

    my ($op_name, $input) = (_find(load_source => $source, 1), $source);
    unless (defined $op_name) {
        # Some formats have file loaders only: use one for a file source.
        # Otherwise look again, now keeping the libvips message.
        my $filename = $source->filename;
        ($op_name, $input) = defined $filename
            ? (_find(load => $filename), $filename)
            : (_find(load_source => $source), $source);
    }
    return Vips::Operation->call($op_name, [$input], \@optional, $option_string)->[0];
}

# new_from_memory is XS (Image.xs).

sub new_from_array {
    my ($class, $array, $scale, $offset) = @_;
    Vips::Error->throw("new_from_array: argument must be a non-empty array reference")
        unless ref $array eq 'ARRAY' && @$array;

    my @rows = ref $array->[0] eq 'ARRAY' ? @$array : ($array);
    my $width = @{ $rows[0] };
    Vips::Error->throw("new_from_array: all rows must be array references of the same length")
        if !$width || grep { ref $_ ne 'ARRAY' || @$_ != $width } @rows;

    my $image = Vips::Image->_new_matrix($width, scalar @rows, [ map { @$_ } @rows ]);
    # a freshly made matrix is private, so it may be changed directly
    $image->_set_type('double', 'scale',  $scale  // 1);
    $image->_set_type('double', 'offset', $offset // 0);
    return $image;
}

# Always the file saver, as pyvips: every format has one (some have no
# target saver), and for .dz it writes the standard Deep Zoom layout.
sub write_to_file {
    my ($self, $file, @optional) = @_;
    _check_object('write_to_file', $self);
    my ($filename, $option_string) = Vips::Operation::_filename_split($file);
    Vips::Operation->call(_find(save => $filename), [$self, $filename],
        \@optional, $option_string);
    return 1;
}

sub write_to_buffer {
    my ($self, $suffix, @optional) = @_;
    _check_object('write_to_buffer', $self);
    my ($filename, $option_string) = Vips::Operation::_filename_split($suffix);

    if (defined(my $op_name = _find(save_target => $filename, 1))) {
        my $target = Vips::Target->new_to_memory;
        Vips::Operation->call($op_name, [$self, $target], \@optional, $option_string);
        return $target->_steal_blob;
    }
    return Vips::Operation->call(_find(save_buffer => $filename), [$self],
        \@optional, $option_string)->[0];
}

sub write_to_target {
    my ($self, $target, $suffix, @optional) = @_;
    _check_object('write_to_target', $self);
    my ($filename, $option_string) = Vips::Operation::_filename_split($suffix);
    Vips::Operation->call(_find(save_target => $filename), [$self, $target],
        \@optional, $option_string);
    return 1;
}

# write_to_memory is XS (Image.xs).

# format => [unpack code, values per band]
my %UNPACK = (
    Vips::Const::VIPS_FORMAT_UCHAR,     => ['C', 1],
    Vips::Const::VIPS_FORMAT_CHAR,      => ['c', 1],
    Vips::Const::VIPS_FORMAT_USHORT,    => ['S', 1],
    Vips::Const::VIPS_FORMAT_SHORT,     => ['s', 1],
    Vips::Const::VIPS_FORMAT_UINT,      => ['L', 1],
    Vips::Const::VIPS_FORMAT_INT,       => ['l', 1],
    Vips::Const::VIPS_FORMAT_FLOAT,     => ['f', 1],
    Vips::Const::VIPS_FORMAT_DOUBLE,    => ['d', 1],
    Vips::Const::VIPS_FORMAT_COMPLEX,   => ['f', 2],
    Vips::Const::VIPS_FORMAT_DPCOMPLEX, => ['d', 2],
);

sub to_array {
    my ($self) = @_;
    _check_object('to_array', $self);
    Vips::Error->throw("to_array: coded images are not supported, decode first")
        if $self->coding != Vips::Const::VIPS_CODING_NONE;

    my ($code, $per_band) = @{ $UNPACK{ $self->format } };
    my $values_per_pixel = $self->bands * $per_band;
    my $width = $self->width;
    my @values = unpack "$code*", $self->write_to_memory;

    my @rows;
    while (@values) {
        my @row = splice @values, 0, $width * $values_per_pixel;
        push @rows, $values_per_pixel == 1
            ? \@row
            : [ map { [ splice @row, 0, $values_per_pixel ] } 1 .. $width ];
    }
    return \@rows;
}

########################################################################
# Changing images: mutate()
#
# libvips images are shared: the operation cache hands the same VipsImage to
# every identical call, and several Perl variables may hold one image. So an
# image is never changed in place. Metadata changes and draw operations are
# done on a private copy inside mutate(), as in pyvips and ruby-vips.

sub mutate {
    my ($self, $code) = @_;
    _check_object('mutate', $self);
    Vips::Error->throw("mutate: argument must be a code reference") unless ref $code eq 'CODE';

    # The copy operation is not cached by libvips, so its result is a new
    # VipsImage nobody else holds. Draw operations render it to memory in
    # place on first use.
    my $image = $self->copy;
    bless $image, 'Vips::MutableImage';
    my $ok = eval { $code->($image); 1 };
    my $error = $@;
    bless $image, 'Vips::Image';    # references kept by $code become read-only
    die $error unless $ok;
    return $image;
}

# Progress reports and cancelling. Returns a copy of the image that reports
# the evaluation of everything built on it: the callback gets
# (percent => ..., eta => ..., run => ..., tpels => ..., npels => ...) from
# libvips worker threads and must not call Vips; a defined false result
# cancels the evaluation (the save or computation then fails with a
# Vips::Error).
sub with_progress {
    my ($self, $code) = @_;
    _check_object('with_progress', $self);
    Vips::Error->throw("with_progress: argument must be a code reference")
        unless ref $code eq 'CODE';
    my $copy = _call('copy', $self, []);    # not cached: private, like mutate
    $copy->_set_progress($code);
    return $copy;
}

for my $name (qw(set set_type remove)) {
    no strict 'refs';
    *{$name} = sub {
        Vips::Error->throw("$name: images can't be changed in place, use "
            . "\$image->mutate(sub { my \$m = shift; \$m->$name(...) })");
    };
}

package Vips::MutableImage;

our @ISA = ('Vips::Image');

my %META_TYPE = (
    gint            => 'int',
    gdouble         => 'double',
    gchararray      => 'string',
    VipsRefString   => 'string',
    VipsBlob        => 'blob',
    VipsArrayInt    => 'array_int',
    VipsArrayDouble => 'array_double',
    VipsImage       => 'image',
);

sub set {
    Vips::_share_ready($_[2]);
    my ($self, $name, $value) = @_;

    my $existing = $self->_get_typeof($name);
    my $type = $existing && $META_TYPE{$existing};
    unless ($type) {
        $type = Vips::Image::_is_image($value)                   ? 'image'
              : ref $value eq 'ARRAY'                            ? 'array_double'
              : Scalar::Util::looks_like_number($value)
                && $value =~ /^[+-]?\d+\z/                       ? 'int'
              : Scalar::Util::looks_like_number($value)          ? 'double'
              :                                                    'string';
    }
    $self->_set_type($type, $name, $value);
    return $self;
}

sub set_type {
    Vips::_share_ready($_[3]);
    my ($self, $type, $name, $value) = @_;
    $self->_set_type($type, $name, $value);
    return $self;
}

sub remove {
    my ($self, $name) = @_;
    return $self->_remove($name);
}

package Vips::Image;

########################################################################
# Operator overloading

use overload
    '+'   => sub {
        my ($l, $r) = @_;
        _is_image($r) ? _call('add', $l, [$r]) : _call('linear', $l, [1, $r]);
    },
    '-'   => sub {
        my ($l, $r, $swap) = @_;
        return _call('subtract', $l, [$r]) if _is_image($r);
        $swap ? _call('linear', $l, [-1, $r]) : _call('linear', $l, [1, _map_const($r, sub { -$_[0] })]);
    },
    '*'   => sub {
        my ($l, $r) = @_;
        _is_image($r) ? _call('multiply', $l, [$r]) : _call('linear', $l, [$r, 0]);
    },
    '/'   => sub {
        my ($l, $r, $swap) = @_;
        return _call('divide', $l, [$r]) if _is_image($r);
        $swap ? ($l ** -1) * $r : _call('linear', $l, [_map_const($r, sub { 1 / $_[0] }), 0]);
    },
    '%'   => sub {
        my ($l, $r, $swap) = @_;
        return _call('remainder', $l, [$r]) if _is_image($r);
        $swap ? _call('remainder', $l->new_from_image($r), [$l]) : _call('remainder_const', $l, [$r]);
    },
    '**'  => sub {
        my ($l, $r, $swap) = @_;
        return _call('math2', $l, [$r, Vips::Const::VIPS_OPERATION_MATH2_POW]) if _is_image($r);
        _call('math2_const', $l, [$swap ? Vips::Const::VIPS_OPERATION_MATH2_WOP
                               : Vips::Const::VIPS_OPERATION_MATH2_POW, $r]);
    },
    '&'   => sub { _boolean(Vips::Const::VIPS_OPERATION_BOOLEAN_AND,    @_) },
    '|'   => sub { _boolean(Vips::Const::VIPS_OPERATION_BOOLEAN_OR,     @_) },
    '^'   => sub { _boolean(Vips::Const::VIPS_OPERATION_BOOLEAN_EOR,    @_) },
    '<<'  => sub { _boolean(Vips::Const::VIPS_OPERATION_BOOLEAN_LSHIFT, @_) },
    '>>'  => sub { _boolean(Vips::Const::VIPS_OPERATION_BOOLEAN_RSHIFT, @_) },
    '=='  => sub { _relational(Vips::Const::VIPS_OPERATION_RELATIONAL_EQUAL,  @_) },
    '!='  => sub { _relational(Vips::Const::VIPS_OPERATION_RELATIONAL_NOTEQ,  @_) },
    '<'   => sub { _relational(Vips::Const::VIPS_OPERATION_RELATIONAL_LESS,   @_) },
    '<='  => sub { _relational(Vips::Const::VIPS_OPERATION_RELATIONAL_LESSEQ, @_) },
    '>'   => sub { _relational(Vips::Const::VIPS_OPERATION_RELATIONAL_MORE,   @_) },
    '>='  => sub { _relational(Vips::Const::VIPS_OPERATION_RELATIONAL_MOREEQ, @_) },
    'neg' => sub { _call('linear', $_[0], [-1, 0]) },
    'abs' => sub { $_[0]->abs },
    'bool' => sub { 1 },
    '""'  => sub { overload::StrVal($_[0]) },
    'eq'  => sub { overload::StrVal($_[0]) eq "$_[1]" },
    'ne'  => sub { overload::StrVal($_[0]) ne "$_[1]" };

sub _map_const {
    my ($value, $fn) = @_;
    return ref $value eq 'ARRAY' ? [ map { $fn->($_) } @$value ] : $fn->($value);
}

my %COMMUTATIVE_BOOLEAN = map { $_ => 1 } (
    Vips::Const::VIPS_OPERATION_BOOLEAN_AND,
    Vips::Const::VIPS_OPERATION_BOOLEAN_OR,
    Vips::Const::VIPS_OPERATION_BOOLEAN_EOR,
);

sub _boolean {
    my ($op, $l, $r, $swap) = @_;
    return _call('boolean', $l, [$r, $op]) if _is_image($r);
    return _call('boolean', $l->new_from_image($r), [$l, $op])
        if $swap && !$COMMUTATIVE_BOOLEAN{$op};
    return _call('boolean_const', $l, [$op, $r]);
}

# relational op for "const OP image" is the mirrored op for "image OP const"
my %MIRROR = (
    Vips::Const::VIPS_OPERATION_RELATIONAL_LESS,   => Vips::Const::VIPS_OPERATION_RELATIONAL_MORE,
    Vips::Const::VIPS_OPERATION_RELATIONAL_LESSEQ, => Vips::Const::VIPS_OPERATION_RELATIONAL_MOREEQ,
    Vips::Const::VIPS_OPERATION_RELATIONAL_MORE,   => Vips::Const::VIPS_OPERATION_RELATIONAL_LESS,
    Vips::Const::VIPS_OPERATION_RELATIONAL_MOREEQ, => Vips::Const::VIPS_OPERATION_RELATIONAL_LESSEQ,
);

sub _relational {
    my ($op, $l, $r, $swap) = @_;
    return _call('relational', $l, [$r, $op]) if _is_image($r);
    $op = $MIRROR{$op} // $op if $swap;
    return _call('relational_const', $l, [$op, $r]);
}

########################################################################
# Convenience methods

# name => [operation, enum argument]
my %SHORTCUT = (
    floor   => [round      => Vips::Const::VIPS_OPERATION_ROUND_FLOOR],
    ceil    => [round      => Vips::Const::VIPS_OPERATION_ROUND_CEIL],
    rint    => [round      => Vips::Const::VIPS_OPERATION_ROUND_RINT],
    sin     => [math       => Vips::Const::VIPS_OPERATION_MATH_SIN],
    cos     => [math       => Vips::Const::VIPS_OPERATION_MATH_COS],
    tan     => [math       => Vips::Const::VIPS_OPERATION_MATH_TAN],
    asin    => [math       => Vips::Const::VIPS_OPERATION_MATH_ASIN],
    acos    => [math       => Vips::Const::VIPS_OPERATION_MATH_ACOS],
    atan    => [math       => Vips::Const::VIPS_OPERATION_MATH_ATAN],
    sinh    => [math       => Vips::Const::VIPS_OPERATION_MATH_SINH],
    cosh    => [math       => Vips::Const::VIPS_OPERATION_MATH_COSH],
    tanh    => [math       => Vips::Const::VIPS_OPERATION_MATH_TANH],
    asinh   => [math       => Vips::Const::VIPS_OPERATION_MATH_ASINH],
    acosh   => [math       => Vips::Const::VIPS_OPERATION_MATH_ACOSH],
    atanh   => [math       => Vips::Const::VIPS_OPERATION_MATH_ATANH],
    log     => [math       => Vips::Const::VIPS_OPERATION_MATH_LOG],
    log10   => [math       => Vips::Const::VIPS_OPERATION_MATH_LOG10],
    exp     => [math       => Vips::Const::VIPS_OPERATION_MATH_EXP],
    exp10   => [math       => Vips::Const::VIPS_OPERATION_MATH_EXP10],
    real    => [complexget => Vips::Const::VIPS_OPERATION_COMPLEXGET_REAL],
    imag    => [complexget => Vips::Const::VIPS_OPERATION_COMPLEXGET_IMAG],
    polar   => [complex    => Vips::Const::VIPS_OPERATION_COMPLEX_POLAR],
    rect    => [complex    => Vips::Const::VIPS_OPERATION_COMPLEX_RECT],
    conj    => [complex    => Vips::Const::VIPS_OPERATION_COMPLEX_CONJ],
    fliphor => [flip       => Vips::Const::VIPS_DIRECTION_HORIZONTAL],
    flipver => [flip       => Vips::Const::VIPS_DIRECTION_VERTICAL],
    rot90   => [rot        => Vips::Const::VIPS_ANGLE_D90],
    rot180  => [rot        => Vips::Const::VIPS_ANGLE_D180],
    rot270  => [rot        => Vips::Const::VIPS_ANGLE_D270],
    bandand => [bandbool   => Vips::Const::VIPS_OPERATION_BOOLEAN_AND],
    bandor  => [bandbool   => Vips::Const::VIPS_OPERATION_BOOLEAN_OR],
    bandeor => [bandbool   => Vips::Const::VIPS_OPERATION_BOOLEAN_EOR],
);

for my $name (keys %SHORTCUT) {
    my ($op, $arg) = @{ $SHORTCUT{$name} };
    no strict 'refs';
    *{$name} = sub { _call($op, $_[0], [$arg]) };
}

sub bandsplit {
    my $self = shift;
    return [ map { _call('extract_band', $self, [$_]) } 0 .. $self->bands - 1 ];
}

# The plain operation method, for class calls of the methods below.
my %generic;
sub _generic {
    my ($name) = @_;
    return $generic{$name} //= _method($name, Vips::Operation->introspect($name));
}

# Class call: Vips::Image->bandjoin([$a, $b]) - the libvips operation.
# Object call: $a->bandjoin($b, 255, ...) - append bands; numbers become
# constant bands, arrayrefs are flattened.
sub bandjoin {
    my $self = shift;
    return _generic('bandjoin')->($self, @_) unless ref $self;

    my @other = map { ref $_ eq 'ARRAY' ? @$_ : $_ } @_;
    return _call('bandjoin_const', $self, [\@other])
        unless grep { _is_image($_) } @other;
    return _call('bandjoin', undef, [[ $self, @other ]]);
}

# $cond->ifthenelse($then, $else, blend => 1); constants in $then / $else are
# matched to the other branch (or to $cond), not to the condition.
sub ifthenelse {
    my $self = shift;
    return _generic('ifthenelse')->($self, @_) unless ref $self;
    Vips::Error->throw("Operation 'ifthenelse' needs 2 required arguments (in1 in2), got "
        . scalar(@_)) if @_ < 2;

    my ($then, $else) = splice @_, 0, 2;
    my $match = _is_image($then) ? $then : _is_image($else) ? $else : $self;
    $then = $match->new_from_image($then) unless _is_image($then);
    $else = $match->new_from_image($else) unless _is_image($else);
    return _call('ifthenelse', $self, [$then, $else], _optional(@_));
}

# $base->composite($overlays, $modes, x => 10, y => 10); $overlays: an image
# or an arrayref of images, $modes: a VIPS_BLEND_MODE_* or an arrayref.
sub composite {
    my $self = shift;
    return _generic('composite')->($self, @_) unless ref $self;
    Vips::Error->throw("Operation 'composite' needs 2 required arguments (overlays modes), got "
        . scalar(@_)) if @_ < 2;

    my ($overlays, $modes) = splice @_, 0, 2;
    my @overlays = ref $overlays eq 'ARRAY' ? @$overlays : ($overlays);
    return _call('composite', undef, [[ $self, @overlays ], $modes], _optional(@_));
}

sub median {
    my ($self, $size) = @_;
    $size //= 3;
    return _call('rank', $self, [$size, $size, int($size * $size / 2)]);
}

sub erode  { $_[0]->_morph($_[1], Vips::Const::VIPS_OPERATION_MORPHOLOGY_ERODE) }
sub dilate { $_[0]->_morph($_[1], Vips::Const::VIPS_OPERATION_MORPHOLOGY_DILATE) }

sub _morph {
    my ($self, $mask, $op) = @_;
    $mask = Vips::Image->new_from_array($mask) unless _is_image($mask);
    return _call('morph', $self, [$mask, $op]);
}

1;

__END__

=head1 NAME

Vips::Image - libvips image

=head1 SYNOPSIS

    use Vips::Image;
    use Vips::Const qw(:kernel :format :access);

    my $image = Vips::Image->new_from_file('input.jpg', access => VIPS_ACCESS_SEQUENTIAL);
    my $small = $image->resize(0.5, kernel => VIPS_KERNEL_LANCZOS3);
    my $brighter = ($small * 1.2 + 10)->cast(VIPS_FORMAT_UCHAR);
    my $png = $brighter->write_to_buffer('.png', compression => 9);

    my ($max, $where) = @{ $image->max(x => 1, y => 1) };
    print "max $max at $where->{x},$where->{y}\n";

=head1 CALLING OPERATIONS

Any libvips operation is available as a method; L<Vips::Operations> lists
them all with their arguments:

    $image->resize(0.5);                                  # required arguments
    $image->resize(0.5, kernel => VIPS_KERNEL_LINEAR);    # + optional ones
    $image->resize(0.5, { kernel => VIPS_KERNEL_LINEAR }); # ... or as a hashref
    Vips::Image->black(100, 100, bands => 3);             # class call
    $image->linear([1, 2, 3], [0, 0, 0]);                 # array arguments
    Vips::Image->bandjoin([$red, $green, $blue]);

The required arguments come first, in the order libvips defines them; for an
object call the image itself is the first of them. The rest are optional
arguments: name =E<gt> value pairs or one hashref (C<_> and C<-> in names are
interchangeable). Enum and flags arguments take integer constants from
L<Vips::Const>. Where an image is expected a number or an arrayref of
numbers may be given: it is turned into a constant image matching the first
image argument.

Operations with one output return it directly; with several outputs an
arrayref is returned. Optional outputs are requested by passing their name
with a true value among the optional arguments; they are returned as a
hashref appended to the outputs.

=head1 ERRORS

All errors are L<Vips::Error> objects: C<message>, C<detail> (the libvips
text) and the C<file> / C<line> of your code. As strings they read like
ordinary Perl errors.

=head1 LOADING

Constructors are class methods. Options are name =E<gt> value pairs after
the required arguments, as for any operation.

=over 4

=item new_from_file($filename, %options)

The loader is chosen from the file contents. Options may also be given in
the name: C<'input.jpg[shrink=2]'>.

=item new_from_buffer($data, $option_string, %options)

An encoded image (JPEG, PNG, ...) in a Perl string.

=item new_from_source($source, $option_string, %options)

From a L<Vips::Source>: a file, memory, a descriptor, a Perl handle or
callbacks.

=item new_from_memory($pixels, $width, $height, $bands, $format)

Raw pixels; C<$format> is a C<VIPS_FORMAT_*> constant.

=item new_from_array(\@matrix, $scale, $offset)

A matrix image (for convolution, morphology etc.) from an arrayref of rows,
or of numbers for a single row.

=back

new_from_memory() does not copy the pixels: the image shares the buffer of
the Perl string through copy-on-write. Changing or freeing the string later
is safe; Perl then copies on its side and the image keeps the old data.
new_from_buffer(), Vips::Source->new_from_memory and every blob argument of
an operation work the same way, so loading a large file from a string costs
no extra memory, whether the string was read at once or built by appending
(as an HTTP body is).

=head1 SAVING

Output methods are called on the image:

=over 4

=item write_to_file($filename, %options)

The format comes from the file name; options may be given in the name too.

=item write_to_buffer($suffix, %options)

Returns the encoded image as a string; C<$suffix> (C<'.png'>,
C<'.jpg[Q=85]'>) selects the format.

=item write_to_target($target, $suffix, %options)

Writes to a L<Vips::Target>.

=item write_to_memory

Raw pixels as a string: row by row, bands interleaved, in the image's
format.

=item to_array

Pixels as an arrayref of rows; a pixel of a multi-band image is an arrayref
of band values.

=back

write_to_buffer() returns the encoded image without an extra copy, and
write_to_memory() writes the pixels straight into the returned string.

write_to_file() always uses the file saver of the format, like pyvips and
the C<vips> command: for example C<.dz> writes a Deep Zoom pyramid
(C<name.dzi> and C<name_files/>); pass
C<< container => VIPS_FOREIGN_DZ_CONTAINER_ZIP >> for a single ZIP file.

Loaders and savers are libvips operations, so they can also be called
directly (C<jpegload>, C<pngsave_buffer>, C<thumbnail_source>, ...); see
L<Vips::Operations>.

=head1 OTHER WAYS TO MAKE IMAGES

Images can also be made by generators (C<black>, C<grey>, C<text>, ...),
copied to memory with C<copy_memory()>, and made from a constant with
C<new_from_image>: an image with the size, format, interpretation,
resolution and offset of C<$image> and one band per value:

    my $red = $image->new_from_image([255, 0, 0]);

=head1 PERFORMANCE

The work happens in libvips; a Perl call costs a few microseconds.

=over 4

=item *

C<< Vips::Image->thumbnail($file, $width, ...) >> decodes a shrunk image
directly - for JPEG many times faster than loading and resizing.

=item *

C<< access => VIPS_ACCESS_SEQUENTIAL >> when loading streams the image
through the pipeline with little memory.

=item *

Pixels are computed when a result is needed (saving, C<avg>, C<getpoint>):
build the pipeline first, then write once.

=item *

C<Vips::cache_set_max_mem>, C<Vips::cache_set_max> and
C<Vips::concurrency_set> tune memory and threads; C<Vips::block_untrusted_set(1)>
for untrusted input.

=back

=head1 THREADS

Perl callbacks (L<Vips::Source>, L<Vips::Target>) may run in libvips
worker threads; they are serialised by one process-wide lock, so a
callback must not wait for another callback. Vips objects are not copied
into new ithreads: a thread sees an unblessed undef in their place and
makes its own objects.

=head1 PROPERTIES AND METADATA

width, height, bands, format, interpretation, coding, xres, yres, xoffset,
yoffset, filename, hasalpha; get($name), get_typeof($name) (the type name of
a field, undef when there is none), get_fields(); describe() gives
C<'309x309 uchar, 3 bands, srgb'> for logs.

=head1 READING PIXELS

    my $pixel = $image->getpoint($x, $y);              # arrayref of band values
    my $bytes = $image->fetch($left, $top, $width, $height);

C<fetch> returns the raw pixels of a rectangle as a string: row by row,
bands interleaved, in the image's format (see L</write_to_memory>
for the whole image). It computes just that part of the pipeline through a
libvips region, without an operation - the way to serve tiles.

=head1 PROGRESS AND CANCELLING

    my $tracked = $image->with_progress(sub {
        my %p = @_;      # percent, eta (seconds), run (seconds), tpels, npels
        warn "$p{percent}%\n";
        return 1;        # a defined false value cancels
    });
    $tracked->resize(0.5)->write_to_file('out.jpg');

C<with_progress> returns a copy of the image; whatever is computed from it
reports progress to the callback, from libvips worker threads, while the
Perl code waits inside the libvips call. The callback must not call Vips.
When it returns a defined false value, or dies, the computation stops and
the libvips call fails with a L<Vips::Error> (the exception text is in it).

=head1 CHANGING IMAGES

Images are never changed in place: the libvips operation cache and other
Perl variables may share them. Metadata is changed, and draw operations may
be combined without copying, inside C<mutate>, which works on a private copy
and returns it:

    my $new = $image->mutate(sub {
        my $m = shift;                       # Vips::MutableImage
        $m->set('my-field', 42);             # type from the value
        $m->set_type('blob', 'icc-profile-data', $bytes);
        $m->remove('exif-data');
        $m->draw_circle(255, 50, 50, 10, fill => 1);   # changes $m
    });

Outside C<mutate>, C<set>, C<set_type> and C<remove> croak, and a draw
operation (C<draw_circle>, C<draw_rect>, ...) returns a changed copy:

    my $marked = $image->draw_rect(255, 0, 0, 10, 10, fill => 1);

=head1 OPERATORS

C<+ - * / % ** & | ^ << E<gt>E<gt> == != < <= E<gt> E<gt>=>, unary minus and
C<abs> work with images, numbers and arrayrefs of numbers (one per band).

=head1 CONVENIENCE METHODS

floor ceil rint, sin cos tan asin acos atan sinh cosh tanh asinh acosh
atanh log log10 exp exp10, real imag polar rect conj, fliphor flipver,
rot90 rot180 rot270, bandand bandor bandeor, bandsplit, median($size),
erode($mask), dilate($mask);

    $image->bandjoin($alpha, 255);              # images and constants
    $cond->ifthenelse($then, 0, blend => 1);    # constants match the other branch
    $base->composite($overlay, VIPS_BLEND_MODE_OVER, x => 10, y => 10);
    $base->composite([$a, $b], [VIPS_BLEND_MODE_OVER, VIPS_BLEND_MODE_ADD]);

=cut
