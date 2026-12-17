package Math::RiceMath::Verify::Error;
use 5.020;
use strict;
use warnings;
use Carp qw(croak);
use overload q{""} => \&message, fallback => 1;
our $VERSION = 'v0.1.2';
my @KIND_NAMES = qw(ok invalid_input no_value format io null_pointer panic unknown_error);
my @NUMBERS    = qw(expected found index expected_value found_value);
my @SUBS       = qw(InvalidInput NoValue Format Io NullPointer Panic UnknownError);
## no critic (Modules::ProhibitMultiplePackages) -- the C kinds are tag classes made in one loop
for my $name ( @SUBS, 'LibraryNotFound' ) {
    my $class = __PACKAGE__ . q{::} . $name;
    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- the loop sets the parent of each tag class
    no strict 'refs';
    @{ $class . '::ISA' } = (__PACKAGE__);
}

sub new {
    my ( $class, %arg ) = @_;
    return bless {%arg}, $class;
}

sub throw {
    my ( $class, %arg ) = @_;
    $class = ref $class || $class;
    if ( $class eq __PACKAGE__ && defined $arg{status} ) {
        my $kind = $arg{status} & 255;
        $class = __PACKAGE__ . q{::} . $SUBS[ $kind - 1 ] if $kind >= 1 && $kind <= @SUBS;
    }
    croak( $class->new(%arg) );
}

sub from_detail {
    my ( $class, $detail ) = @_;
    my $code    = $detail->code;
    my $present = $detail->set;
    my %arg     = ( status => $code, field => $detail->field, reason => $detail->reason );
    for my $text (qw(field reason)) {
        $arg{$text} =~ s/\x00.*\z//msx;
    }
    for my $bit ( 0 .. $#NUMBERS ) {
        my $method = $NUMBERS[$bit];
        $arg{$method} = $detail->$method if $present & ( 1 << $bit );
    }
    return $class->throw(%arg);
}

sub position {
    my ($self) = @_;
    return defined $self->{status} ? $self->{status} >> 8 : 0;
}

sub kind {
    my ($self) = @_;
    return defined $self->{status} ? $self->{status} & 255 : undef;
}

sub kind_name {
    my ($self) = @_;
    my $kind = $self->kind;
    return defined $kind ? ( $KIND_NAMES[$kind] // 'unknown_error' ) : 'library_not_found';
}
for my $number ( @NUMBERS, qw(status field reason) ) {
    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- the loop installs one reader per number field
    no strict 'refs';
    *{ __PACKAGE__ . q{::} . $number } = sub { return $_[0]{$number} };
}

sub message {
    my ($self) = @_;
    my $text = $self->kind_name;
    $text .= ": $self->{reason}"          if defined $self->{reason} && length $self->{reason};
    $text .= " (argument $self->{field})" if defined $self->{field}  && length $self->{field};
    return $text;
}
1;
__END__

=head1 NAME

Math::RiceMath::Verify::Error - error classes of Math::RiceMath::Verify

=head1 DESCRIPTION

C<throw> raises the C kind subclass (or C<LibraryNotFound> for a missing library).
Objects stringify with C<message>. Readers expose the status, kind, position,
texts and present numeric detail fields; unset numbers return undef.

=cut
