package Local::Fixture::Record;

# A hash-based class to dig through: an accessor per field, and methods that
# show context, return lists and strings, warn, throw and leave loops. Each
# field is kept under a private key, _customer for customer, so reading a key
# by a method's name never finds what the method returns

use strict;
use warnings;

use Carp qw(carp confess croak);

my @ACCESSOR_FIELDS = qw(customer address city unblessed_hash name);
my @FIELDS          = ( @ACCESSOR_FIELDS, 'tags' );
my %IS_FIELD        = map { $_ => 1 } @FIELDS;

sub new {
    my ( $class, %fields ) = @_;

    if ( my @unknown_fields = grep { !$IS_FIELD{$_} } sort keys %fields ) {
        confess "Unknown fields: @unknown_fields";
    }

    my %private_fields = map { ( "_$_" => $fields{$_} ) } keys %fields;
    my $new_record     = bless \%private_fields, $class;

    return $new_record;
}

for my $field (@ACCESSOR_FIELDS) {
    no strict 'refs';    ## no critic (ProhibitNoStrict) one accessor per field
    *{$field} = sub { return $_[0]{"_$field"} };
}

sub tags {
    my ($self) = @_;

    return @{ $self->{_tags} };
}

# Records the context it was called in, for last_context, under a private key
sub note_context {
    my ($self) = @_;

    my $wantarray = wantarray;

    $self->{_last_context}
        = $wantarray         ? 'list'
        : defined $wantarray ? 'scalar'
        :                      'void';

    return $self;
}

sub last_context {
    my ($self) = @_;

    return $self->{_last_context};
}

# The package that caller says called it
sub calling_package {
    my $calling_package = caller;

    return $calling_package;
}

sub nothing {
    return;
}

sub class_name {
    return 'Local::Fixture::Record';
}

sub describe {
    my ($class) = @_;

    my $description = "the $class class";

    return $description;
}

sub fail_with_string {
    die "failed in a method\n";
}

sub fail_with_object {
    die Local::Fixture::Record->new( name => 'an exception object' );
}

# These act on whatever loop the call is in
sub leave_loop {    ## no critic (RequireFinalReturn) last leaves it
    no warnings 'exiting';
    last;
}

sub leave_labeled_loop {    ## no critic (RequireFinalReturn) last leaves it
    no warnings 'exiting';
    last CALLERS_LOOP;
}

sub start_next_pass {    ## no critic (RequireFinalReturn) next leaves it
    no warnings 'exiting';
    next;
}

# Only the first time it is called, or the loop would never end
sub redo_pass_once {
    my ($self) = @_;

    no warnings 'exiting';
    redo if !$self->{_redone}++;

    return $self;
}

# Reports the line that called it
sub fail_with_croak {
    croak 'croaked in a method';
}

# Reports the line that called it
sub warn_with_carp {
    carp 'carped in a method';

    return;
}

1;
