package Devel::Pinpoint::Dereference;
use v5.38;
use warnings FATAL => 'all';
use Exporter 'import';

use Devel::Pinpoint::Source qw(printable);

our @EXPORT_OK = qw(note_of);

my $NAME = qr/".*?"/s;

# What perl says when a value is not what is needed to dereference it, or to call a method on it. The function gets what was
# matched, and what is known of the value: its kind, such as "ARRAY reference", or its text when it is no reference.
my @ERRORS = (
    [ qr/\ACan't call method $NAME on an undefined value at / => sub ($matched, $value) { defined($value->{kind} // $value->{text}) ? undef : 'undef' } ],
    [ qr/\ACan't call method $NAME on unblessed reference at / => sub ($matched, $value) { $value->{kind} } ],
    [ qr/\ACan't call method $NAME without a package or object reference at / => sub ($matched, $value) { defined $value->{text} ? qq{"$value->{text}"} : undef } ],
    [ qr/\ACan't locate object method $NAME via package "(.*?)" (?:at |\()/s => \&_note_of_class ],
    [ qr/\ACan't use an undefined value as an? \w+ reference at / => sub ($matched, $value) { 'undef' } ],
    [ qr/\ACan't use string \((".*"(?:\.\.\.)?)\) as an? \w+ ref while /s => sub ($matched, $value) { $matched } ],
    [ qr/\ANot an? (\w+) reference at / => sub ($matched, $value) { $value->{kind} // "not $matched" } ],
);

# In $x->Other::name and $x->SUPER::name the class is not the one of $x
sub _note_of_class ($class, $value) {
    return qq{"$class"} if defined $value->{text} && $value->{text} eq $class;
    return defined $value->{kind} && $value->{kind} eq "$class object" ? $value->{kind} : undef;
}

# The note for the value, or nothing when the message is about something else
sub note_of ($message, $value) {
    for (@ERRORS) {
        my ($pattern, $describe) = @$_;
        next if $message !~ $pattern;
        return printable($describe->($1, $value) // return);
    }
    return;
}

1;
