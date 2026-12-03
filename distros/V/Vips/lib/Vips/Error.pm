package Vips::Error;

use strict;
use warnings;

our $VERSION = '1.00';

use overload
    '""'     => \&as_string,
    'bool'   => sub { 1 },
    fallback => 1;

sub new {
    my ($class, %args) = @_;
    return bless {
        message => $args{message} // 'Unknown error',
        detail  => $args{detail}  // '',
        file    => $args{file},
        line    => $args{line},
    }, $class;
}

# Vips::Error->throw($message, $detail) - die at the caller's location.
sub throw {
    my ($class, $message, $detail) = @_;
    my $error = $class->new(message => $message, detail => $detail);
    die $error->relocate;
}

# Set file / line to the first statement outside the binding (the same rule
# the XS code uses, see vp_caller_cop in vips_perl.h).
sub relocate {
    my ($self) = @_;
    my ($file, $line) = Vips::_caller_location();
    @$self{qw(file line)} = ($file, $line) if defined $line;
    return $self;
}

sub message { $_[0]{message} }
sub detail  { $_[0]{detail} }
sub file    { $_[0]{file} }
sub line    { $_[0]{line} }

sub as_string {
    my ($self) = @_;
    my $text = $self->{message};
    $text .= ": $self->{detail}" if length $self->{detail};
    $text .= " at $self->{file} line $self->{line}" if defined $self->{line};
    return "$text.\n";
}

1;

__END__

=head1 NAME

Vips::Error - exception thrown by PerlVips

=head1 SYNOPSIS

    use Vips::Image;

    my $image = eval { Vips::Image->new_from_file('broken.jpg') };
    if (my $error = $@) {
        die $error unless ref $error && $error->isa('Vips::Error');
        warn "failed: ", $error->message, "\n";
        warn "libvips says: ", $error->detail, "\n" if length $error->detail;
        warn "at ", $error->file, " line ", $error->line, "\n";
    }

=head1 DESCRIPTION

Every error raised by PerlVips - libvips failures as well as wrong
arguments - is a C<Vips::Error> object. As a string it reads like an
ordinary Perl error message:

    Can't build operation extract_area: extract_area: bad extract area at script.pl line 10.

=head1 METHODS

=over 4

=item message

What failed, e.g. C<Can't build operation extract_area>.

=item detail

The message of libvips, or an empty string for errors detected by the
binding itself (wrong arguments etc.).

=item file, line

Where in the calling code the error happened.

=back

Exceptions thrown by your own code inside C<mutate> are passed through
unchanged. An exception in a L<Vips::Source> / L<Vips::Target> callback or a
C<with_progress> callback becomes a libvips error instead: the libvips call
fails with a C<Vips::Error> whose C<detail> contains the exception text.

=cut
