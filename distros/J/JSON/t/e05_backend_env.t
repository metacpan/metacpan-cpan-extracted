use strict;
use warnings;
use Test::More;
use File::Spec;
use File::Temp qw/tempfile/;

my $lib = File::Spec->rel2abs('lib');

# the value goes through %ENV and the code through a file, so nothing
# needs to be quoted for the shell
my ($fh, $script) = tempfile(UNLINK => 1);
print $fh 'eval { require JSON; 1 } or do { print "ERROR: $@"; exit }; print "BACKEND: ", JSON->backend, "\n"';
close $fh;

sub run_with_backend {
    my ($backend, @opts) = @_;
    local $ENV{PERL_JSON_BACKEND} = $backend;
    local $ENV{PERL5OPT};
    return scalar `"$^X" @opts "-I$lib" "$script"`;
}

# only the documented module names are accepted
for my $value ('Foo::JSON::XS', 'JSON::PP::Foo', 'JSON::XSX', 'json::pp',
               'Foo::JSON::PP,JSON::PP') {
    like run_with_backend($value), qr/PERL_JSON_BACKEND' is invalid/, "'$value' is refused";
}

my %expected = (
    'JSON::backportPP'        => 'JSON::Backend::PP',
    'JSON::PP'                => 'JSON::Backend::PP',
    '0'                       => 'JSON::Backend::PP',
    'JSON::XS,JSON::PP'       => 'JSON::Backend::',
    ' JSON::XS , JSON::PP '   => 'JSON::Backend::',
    'Cpanel::JSON::XS,JSON::PP' => 'JSON::Backend::',
    '1'                       => 'JSON::Backend::',
);
for my $value (sort keys %expected) {
    like run_with_backend($value), qr/^BACKEND: \Q$expected{$value}\E/,
        "'$value' is accepted";
}

# a valid name from the environment also works in taint mode
like run_with_backend('JSON::PP', '-T'), qr/^BACKEND: JSON::Backend::PP/,
    'taint mode';

done_testing;
