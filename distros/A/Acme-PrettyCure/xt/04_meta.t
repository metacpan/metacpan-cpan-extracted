use v5.44;
use Test::More;
use CPAN::Meta;
use CPAN::Meta::Validator;

# META.json (written by `minil build`) follows the CPAN::Meta::Spec (#21). The version of Perl it needs
# is checked by scripts/check-perl-version.pl, with cpanfile.

my $struct = CPAN::Meta->load_file('META.json')->as_struct;
my $v      = CPAN::Meta::Validator->new($struct);
ok($v->is_valid, 'META.json is valid') or diag join "\n", $v->errors;
is($struct->{name}, 'Acme-PrettyCure', 'the name of the distribution');

done_testing;
