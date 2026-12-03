#!/usr/bin/perl
# Generate the reference of all libvips operations from introspection of the
# installed libvips:
#
#   perl -Mblib tools/gen-operations-pod.pl > lib/Vips/Operations.pod
#
# Rerun it after upgrading libvips; t/operations-pod.t checks that the
# generator works and that its output is valid POD.
use strict;
use warnings;

use Vips::Image;
use Vips::Const ();

# VipsArgumentFlags
use constant {
    ARG_REQUIRED   => 0x01,
    ARG_CONSTRUCT  => 0x02,
    ARG_INPUT      => 0x10,
    ARG_OUTPUT     => 0x20,
    ARG_DEPRECATED => 0x40,
    ARG_MODIFY     => 0x80,
};

# VipsOperationFlags
use constant {
    OP_DEPRECATED => 0x08,
    OP_UNTRUSTED  => 0x10,
};

my %SIMPLE_TYPE = (
    gboolean        => 'boolean',
    gint            => 'integer',
    guint           => 'integer',
    gint64          => 'integer',
    guint64         => 'integer',
    gdouble         => 'number',
    gfloat          => 'number',
    gchararray      => 'string',
    VipsArrayDouble => 'number or arrayref of numbers',
    VipsArrayInt    => 'integer or arrayref of integers',
    VipsArrayImage  => 'arrayref of images (numbers become constant images)',
    VipsBlob        => 'string of bytes',
    VipsInterpolate => 'interpolator name (nearest, bilinear, bicubic, lbb, nohalo, vsqbs)',
    VipsSource      => 'L<Vips::Source>',
    VipsTarget      => 'L<Vips::Target>',
);

my %enum_values;    # GType => { value => nick }

sub esc {
    my $text = shift // '';
    $text =~ s/([<>])/$1 eq '<' ? 'E<lt>' : 'E<gt>'/ge;
    return $text;
}

sub perl_name {
    (my $name = shift) =~ tr/-/_/;
    return $name;
}

sub enum_values {
    my $type = shift;
    $enum_values{$type} //= { reverse Vips::Operation::_enum_values($type) };
    return $enum_values{$type};
}

# Constant name (if Vips::Const has one) or "N (nick)" for an enum value.
sub enum_value_text {
    my ($type, $value) = @_;
    my $nick = enum_values($type)->{$value};
    if (my $tag = $Vips::Const::ENUM_TYPES{$type}) {
        for my $name (@{ $Vips::Const::EXPORT_TAGS{$tag} }) {
            return "C<$name>" if Vips::Const->can($name)->() == $value;
        }
    }
    return defined $nick ? "C<$value> ($nick)" : "C<$value>";
}

sub type_text {
    my ($arg) = @_;
    my $type = $arg->{type};

    if ($arg->{flags} & ARG_OUTPUT) {
        my %out = (
            VipsArrayDouble => 'arrayref of numbers',
            VipsArrayInt    => 'arrayref of integers',
            VipsArrayImage  => 'arrayref of L<Vips::Image>',
        );
        return $out{$type} if $out{$type};
    }

    return 'L<Vips::Image> to draw on; a changed copy is returned '
        . '(inside C<mutate> the mutable image itself is changed)'
        if $arg->{flags} & ARG_MODIFY;
    if ($type eq 'VipsImage') {
        return $arg->{flags} & ARG_INPUT
            ? 'L<Vips::Image> (a number or arrayref of numbers becomes a constant image)'
            : 'L<Vips::Image>';
    }
    return $SIMPLE_TYPE{$type} if $SIMPLE_TYPE{$type};

    if ($arg->{kind}) {
        my $what = $arg->{kind} eq 'flags'
            ? "integer, flags C<$type> (combine with C<|>)"
            : "integer, enum C<$type>";
        if (my $tag = $Vips::Const::ENUM_TYPES{$type}) {
            my $prefix = 'VIPS_' . uc($tag) . '_';
            return "$what: C<${prefix}*> constants (C<use Vips::Const qw(:$tag)>)";
        }
        my $values = enum_values($type);
        return "$what: "
            . join(', ', map { "$_ ($values->{$_})" }
                grep { $values->{$_} ne 'last' } sort { $a <=> $b } keys %$values);
    }
    return "C<$type>";
}

sub number_text {
    my $n = shift;
    return $n == int($n) && abs($n) < 1e15 ? int($n) : sprintf('%g', $n);
}

sub details_text {
    my ($arg) = @_;
    return '' if $arg->{flags} & ARG_OUTPUT;
    my @parts;
    if (exists $arg->{default} && defined $arg->{default}) {
        my $d = $arg->{default};
        my $text = $arg->{type} eq 'gboolean' ? ($d ? 'true' : 'false')
                 : $arg->{kind}                 ? enum_value_text($arg->{type}, $d)
                 : $arg->{type} eq 'gchararray' ? qq{"} . esc($d) . qq{"}
                 :                                number_text($d);
        push @parts, "default $text";
    }
    if (exists $arg->{minimum}) {
        push @parts, 'range ' . number_text($arg->{minimum}) . ' .. '
            . number_text($arg->{maximum});
    }
    return @parts ? ' (' . join(', ', @parts) . ')' : '';
}

sub item {
    my ($name, $arg) = @_;
    my $blurb = esc($arg->{blurb});
    $blurb .= '.' if length $blurb && $blurb !~ /[.!?]$/;
    return "=item C<$name>\n\n" . type_text($arg) . details_text($arg)
        . ($blurb ? ". $blurb" : '.') . "\n\n";
}

sub section {
    my ($title, @items) = @_;
    return '' unless @items;
    return "$title:\n\n=over 4\n\n" . join('', @items) . "=back\n\n";
}

sub operation_pod {
    my ($nickname, $description, $op_flags) = @_;

    my @args = grep { $_->{flags} & ARG_CONSTRUCT } Vips::Operation::_arg_info($nickname);
    my $required = sub { ($_[0]{flags} & ARG_REQUIRED) && !($_[0]{flags} & ARG_DEPRECATED) };

    my @in_req  = grep { ($_->{flags} & ARG_INPUT)  && $required->($_) } @args;
    my @in_opt  = grep { ($_->{flags} & ARG_INPUT)  && !$required->($_)
                         && !($_->{flags} & ARG_DEPRECATED) } @args;
    my @out_req = grep { ($_->{flags} & ARG_OUTPUT) && $required->($_) } @args;
    my @out_opt = grep { ($_->{flags} & ARG_OUTPUT) && !$required->($_)
                         && !($_->{flags} & ARG_DEPRECATED) } @args;
    my @modify  = grep { $_->{flags} & ARG_MODIFY } @in_req;

    # Synopsis. An operation whose first required input is an image is
    # called on that image.
    my @call_args = @in_req;
    my $invocant = 'Vips::Image';
    if (@in_req && $in_req[0]{type} eq 'VipsImage') {
        $invocant = '$' . perl_name($in_req[0]{name});
        shift @call_args;
    }
    my @required_names = map { '$' . perl_name($_->{name}) } @call_args;
    my $args = sub { my $list = join ', ', @required_names, @_; length $list ? "($list)" : '' };

    my @results = ((map { perl_name($_->{name}) } @out_req),
                   (map { 'drawn' } @modify));
    my $assign = !@results     ? ''
               : @results == 1 ? "my \$$results[0] = "
               : 'my ($' . join(', $', @results) . ') = @{ ';
    my $close = @results > 1 ? ' }' : '';

    my $synopsis = "    $assign$invocant->$nickname" . $args->() . "$close;\n";
    if (@in_opt) {
        my @shown = map { perl_name($_->{name}) . ' => ...' } @in_opt[0 .. ($#in_opt < 2 ? $#in_opt : 2)];
        push @shown, '...' if @in_opt > 3;
        $synopsis .= "    $assign$invocant->$nickname" . $args->(@shown) . "$close;\n";
    }
    if (@out_opt) {
        my $name = perl_name($out_opt[0]{name});
        my @all = (@results, 'opt');
        $synopsis .= '    my ($' . join(', $', @all) . ") = \@{ $invocant->$nickname"
            . $args->("$name => 1") . " };\n";
    }

    my $pod = "=head2 $nickname\n\n$synopsis\n" . ucfirst(esc($description)) . ".\n\n";
    $pod .= "Untrusted: blocked by C<Vips::block_untrusted_set(1)>.\n\n"
        if $op_flags & OP_UNTRUSTED;

    $pod .= section('Required arguments',
        map { item(perl_name($_->{name}), $_) } @in_req);
    $pod .= section('Optional arguments (name =E<gt> value pairs)',
        map { item(perl_name($_->{name}), $_) } @in_opt);
    $pod .= section('Results',
        (map { item(perl_name($_->{name}), $_) } @out_req),
        (map { "=item C<drawn>\n\nL<Vips::Image>: the changed copy of C<"
                 . perl_name($_->{name}) . ">.\n\n" } @modify));
    $pod .= section('Optional results (request with name =E<gt> 1, returned in a hashref after the results)',
        map { item(perl_name($_->{name}), $_) } @out_opt);
    return $pod;
}

my @operations = sort { $a->[0] cmp $b->[0] }
                 grep { !($_->[2] & OP_DEPRECATED) } Vips::Operation::_operations();

my $version = Vips::version_string();
my $count = @operations;

print <<"POD";
=head1 NAME

Vips::Operations - reference of libvips operations callable from Perl

=head1 DESCRIPTION

Generated by F<tools/gen-operations-pod.pl> from libvips $version
($count operations, deprecated ones left out). The set of operations and
their arguments depend on the libvips version and on how it was built.

The copy in the distribution was made from the libvips used to prepare the
release; C<make> generates it again from the libvips the module is built
with, so the installed reference describes your libvips.

Every operation is a method of L<Vips::Image>:

    \$result = \$image->name(\@required, name => \$value, ...);
    \$result = \$image->name(\@required, { name => \$value, ... });
    \$result = Vips::Image->name(\@required, name => \$value, ...);

=over 4

=item *

The required arguments come first, in the order listed. When the first
of them is an image, call the operation on that image and leave it out;
otherwise call it on the class. Array arguments are passed as arrayrefs.

=item *

Optional arguments follow as name =E<gt> value pairs or as one hashref;
C<_> and C<-> in names are interchangeable.

=item *

One result is returned as is; several results as an arrayref. Optional
results are requested with name =E<gt> 1 and returned in a hashref appended
to the results.

=item *

Enum and flags arguments take integer constants from L<Vips::Const>.

=item *

Loaders and savers are usually called through C<new_from_file>,
C<new_from_buffer>, C<write_to_file>, C<write_to_buffer> etc. of
L<Vips::Image>, which pick the right one from the file name or data.

=back

=head1 OPERATIONS

POD

print operation_pod(@$_) for @operations;

print <<'POD';
=head1 SEE ALSO

L<Vips::Image>, L<Vips::Const>, L<https://www.libvips.org/API/current/>

=cut
POD
