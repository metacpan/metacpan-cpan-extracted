package Vips::Operation;

use strict;
use warnings;
use Scalar::Util ();

use Vips;    # vips_init()
use Vips::Error;

use constant {
    VIPS_ARGUMENT_NONE         => 0x0000,
    VIPS_ARGUMENT_REQUIRED     => 0x0001,
    VIPS_ARGUMENT_CONSTRUCT    => 0x0002,
    VIPS_ARGUMENT_SET_ONCE     => 0x0004,
    VIPS_ARGUMENT_SET_ALWAYS   => 0x0008,
    VIPS_ARGUMENT_INPUT        => 0x0010,
    VIPS_ARGUMENT_OUTPUT       => 0x0020,
    VIPS_ARGUMENT_DEPRECATED   => 0x0040,
    VIPS_ARGUMENT_MODIFY       => 0x0080,
    VIPS_ARGUMENT_NON_HASHABLE => 0x0100,
};

our $VERSION = '1.00';

require XSLoader;
XSLoader::load(__PACKAGE__, $VERSION);

my %introspect;

# Argument metadata of an operation, computed once per operation name:
#   input_required / output_required  - arrayrefs of names, in call order
#   input_optional / output_optional  - hashrefs name => 1
#   types         - name => GType name
#   image_args    - name => 1 for VipsImage / VipsArrayImage inputs
#                   (numbers given there become constant images)
#   modify        - arrayref of input images the operation draws into
#   is_modify     - the same as a hashref
sub introspect {
    my ($class, $name) = @_;
    return $introspect{$name} //= _introspect($name);
}

sub _introspect {
    my ($name) = @_;
    my %data = (
        input_required  => [],
        input_optional  => {},
        output_required => [],
        output_optional => {},
        types           => {},
        image_args      => {},
        modify          => [],
        is_modify       => {},
    );
    for my $arg (_arg_info($name)) {
        my ($arg_name, $flags, $type) = @$arg{qw(name flags type)};
        next unless $flags & VIPS_ARGUMENT_CONSTRUCT;

        my $prefix = $flags & VIPS_ARGUMENT_INPUT  ? 'input'  :
                     $flags & VIPS_ARGUMENT_OUTPUT ? 'output' :
                     next;

        $data{types}{$arg_name} = $type;
        if ($prefix eq 'input') {
            $data{image_args}{$arg_name} = 1
                if $type eq 'VipsImage' || $type eq 'VipsArrayImage';
            if ($flags & VIPS_ARGUMENT_MODIFY) {
                push @{ $data{modify} }, $arg_name;
                $data{is_modify}{$arg_name} = 1;
            }
        }
        if (($flags & VIPS_ARGUMENT_REQUIRED) && !($flags & VIPS_ARGUMENT_DEPRECATED)) {
            push @{ $data{"${prefix}_required"} }, $arg_name;
        } else {
            $data{"${prefix}_optional"}{$arg_name} = 1;
        }
    }
    $data{gtype} = _gtype($name);
    return \%data;
}

sub _is_image {
    my ($value) = @_;
    return ref($value) eq 'Vips::Image'
        || (Scalar::Util::blessed($value) && $value->isa('Vips::Image'));
}

# First image among the values (looking one level into arrayrefs).
sub _find_image {
    for my $value (@_) {
        return $value if _is_image($value);
        if (ref $value eq 'ARRAY') {
            for (@$value) {
                return $_ if _is_image($_);
            }
        }
    }
    return;
}

# Value for an image argument: a constant (number or arrayref of numbers)
# becomes an image matching $match, as pyvips does; for VipsArrayImage each
# element is converted.
sub _prepare_image_arg {
    my ($match, $type, $arg, $value) = @_;
    if ($type eq 'VipsArrayImage') {
        return $value unless ref $value eq 'ARRAY';
        return [ map { _is_image($_) ? $_ : _imageize($match, $arg, $_) } @$value ];
    }
    return _is_image($value) ? $value : _imageize($match, $arg, $value);
}

sub _imageize {
    my ($match, $arg, $value) = @_;
    Vips::Error->throw("Argument '$arg' needs an image, and there is no image to match the constant to")
        unless $match;
    return $match->new_from_image($value);
}

# Low-level call: Vips::Operation->call($name, \@required, $optional, $option_string)
# with $optional an arrayref of name => value pairs or a hashref.
# Returns an arrayref of the required outputs (plus images changed by draw
# operations, plus a hashref of requested optional outputs).
sub call {
    my ($class, $name, $required, $optional, $option_string) = @_;
    return _run($class->introspect($name), $name, $required, $optional, $option_string);
}

# The call with the introspection data in hand (Vips::Image keeps it in the
# method closure). Prepares the inputs and the list of outputs in Perl, then
# one XS call (_execute) creates, sets, builds, reads and releases the
# operation.
sub _run {
    my ($introspect, $name, $required, $optional, $option_string) = @_;

    my $input_required = $introspect->{input_required};
    my $types = $introspect->{types};
    my $image_args = $introspect->{image_args};
    my $is_modify = $introspect->{is_modify};

    Vips::Error->throw("Invalid required arguments list for '$name': expected "
        . scalar(@$input_required) . " (" . join(', ', @$input_required) . ")")
        if ref($required) ne 'ARRAY' || @$required != @$input_required;

    my $match = %$image_args ? _find_image(@$required) : undef;
    my %modified;    # arg name => image the operation draws into

    my @names = @$input_required;
    my @values;
    for my $i (0 .. $#$input_required) {
        my $arg   = $input_required->[$i];
        my $value = $required->[$i];
        Vips::Error->throw("Missing '$arg' required argument") unless defined $value;

        if ($image_args->{$arg} && ref($value) ne 'Vips::Image') {
            if ($is_modify->{$arg}) {
                Vips::Error->throw("Argument '$arg' of '$name' must be an image")
                    unless _is_image($value);
            } else {
                $value = _prepare_image_arg($match, $types->{$arg}, $arg, $value);
            }
        }
        if ($is_modify->{$arg}) {
            # Draw operations change their image in place. An ordinary image
            # may be shared (libvips operation cache, other Perl variables),
            # so draw into a private copy and return it. Inside mutate() the
            # mutable image is private already and is changed directly.
            $value = $value->_private_copy unless $value->isa('Vips::MutableImage');
            $modified{$arg} = $value;
        }
        push @values, $value;
    }

    my @outputs = @{ $introspect->{output_required} };
    my @want_keys;    # optional outputs: caller's names, in the order of @outputs
    if ($optional) {
        my @pairs = ref $optional eq 'HASH'  ? %$optional
                  : ref $optional eq 'ARRAY' ? @$optional
                  : Vips::Error->throw("Optional arguments of '$name' must be name => value pairs");
        Vips::Error->throw("Odd number of elements in optional arguments of '$name'")
            if @pairs % 2;

        my %set;
        while (@pairs) {
            my ($key, $value) = splice @pairs, 0, 2;
            Vips::Error->throw("Optional argument name of '$name' must be a string")
                if !defined $key || ref $key;
            (my $arg = $key) =~ tr/_/-/;
            Vips::Error->throw("Can't set option $key twice") if $set{$arg}++;

            if ($introspect->{output_optional}{$arg}) {
                if ($value) {
                    push @outputs, $arg;
                    push @want_keys, $key;
                }
            } elsif ($introspect->{input_optional}{$arg}) {
                $value = _prepare_image_arg($match, $types->{$arg}, $arg, $value)
                    if $image_args->{$arg} && ref($value) ne 'Vips::Image';
                push @names, $arg;
                push @values, $value;
            } else {
                Vips::Error->throw("Unknown option '$key' for operation '$name'");
            }
        }
    }

    my @output = _execute($introspect->{gtype}, $name, \@names, \@values, $option_string, \@outputs);

    if (@want_keys) {
        my @wanted = splice @output, -@want_keys;
        push @output, map { $modified{$_} } @{ $introspect->{modify} } if %modified;
        my %optional_output;
        @optional_output{@want_keys} = @wanted;
        push @output, \%optional_output;
    } elsif (%modified) {
        push @output, map { $modified{$_} } @{ $introspect->{modify} };
    }

    return \@output;
}

1;

__END__

=head1 NAME

Vips::Operation - low-level access to libvips operations

=head1 SYNOPSIS

    use Vips::Image;
    use Vips::Const qw(:kernel);

    # the same as $image->resize(0.5, kernel => VIPS_KERNEL_NEAREST)
    my ($small) = @{ Vips::Operation->call('resize', [$image, 0.5],
        { kernel => VIPS_KERNEL_NEAREST }) };

    my $info = Vips::Operation->introspect('resize');
    print "@{ $info->{input_required} }\n";    # in scale

=head1 DESCRIPTION

Normally operations are called as methods of L<Vips::Image> (see
L<Vips::Image/CALLING OPERATIONS> and L<Vips::Operations>). This class is the
layer underneath: a call by operation name with the arguments already
split, and the argument metadata the binding uses.

=head1 METHODS

=over 4

=item call($name, \@required, $optional, $option_string)

Runs operation C<$name>. C<\@required> holds the required arguments in
libvips order (for a method of an image, the image is the first of them).
C<$optional> is undef, an arrayref of C<< name => value >> pairs or a hashref;
C<$option_string> is an optional libvips option string such as
C<'vscale=3'>. Argument values are converted as described in
L<Vips::Image/CALLING OPERATIONS>.

Returns an arrayref: the required outputs in libvips order, then images
changed by a draw operation, then a hashref of the optional outputs that
were requested with a true value, if any. Errors are thrown as
L<Vips::Error>.

=item introspect($name)

The arguments of operation C<$name>, as a hashref computed once per name and
shared by every caller (don't change it):

=over 4

=item input_required, output_required

Arrayrefs of argument names in call order.

=item input_optional, output_optional

Hashrefs C<< name => 1 >>.

=item types

Hashref of argument name to GType name (C<'VipsImage'>, C<'gdouble'>,
C<'VipsKernel'>, ...).

=item image_args

Hashref C<< name => 1 >> of image inputs (C<VipsImage> and
C<VipsArrayImage>); a number or an arrayref of numbers given there becomes a
constant image.

=item modify, is_modify

The input images a draw operation changes, as an arrayref and as a hashref.

=item gtype

The GType of the operation (internal, used to create it).

=back

Names are the libvips ones, with C<-> (C<x-array>); optional arguments
given to C<call> and to methods of L<Vips::Image> may use C<_> instead.

=back

=head1 SEE ALSO

L<Vips::Image>, L<Vips::Operations>, L<Vips::Error>.

=cut
