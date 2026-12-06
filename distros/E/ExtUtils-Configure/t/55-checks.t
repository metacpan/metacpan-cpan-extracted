use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use Config;
use ExtUtils::Configure ();

plan skip_all => 'needs fork' unless $Config{d_fork};

my $prefix = Fixture::dist();
Fixture::installed_record($prefix, 'Bee::Lib', version => '0.44', headers => ['b.h']);
Fixture::installed_record($prefix, 'Needy::Lib', version => '1', headers => ['n.h'], requires => { 'Gone::Lib' => '2' });
my $at  = "$prefix/Bee/Lib/Install";
my $dir = Fixture::dist('lib/Aye/Lib.pm' => Fixture::module('Aye::Lib', '0.01'));

sub configure {
    my (@uses) = @_;
    return Fixture::child($dir, sub {
        @INC = ($prefix, @INC);
        ExtUtils::Configure::arguments(NAME => 'Aye::Lib', uses => \@uses);
    });
}

{
    my ($exit, $said) = configure({ name => 'Bee::Lib', version => '0.45' });
    is($exit, 0, 'a provider below its floor exits 0');
    like($said, qr/^Aye::Lib needs Bee::Lib 0\.45 or later, and found Bee::Lib 0\.44 at \Q$at\E\.$/m, 'and prints both versions and where');
}

is((configure({ name => 'Bee::Lib', version => '0.44' }))[0], 7, 'a provider at its floor carries on');
is((configure({ name => 'Bee::Lib', version => '0.4' }))[0], 7, 'as does one above it');
is((configure({ name => 'Bee::Lib' }))[0], 7, 'and one with no floor');

{
    my ($exit, $said) = configure({ name => 'Bee::Lib', header => 'b_abi_two.h' });
    is($exit, 0, 'a header that is not there exits 0');
    like($said, qr/^Aye::Lib needs b_abi_two\.h from Bee::Lib, and Bee::Lib 0\.44 at \Q$at\E does not have it\.$/m, "and prints the header's name");
}

is((configure({ name => 'Bee::Lib', header => 'b.h' }))[0], 7, 'a header that is there carries on');

{
    my ($exit, $said) = configure({ name => 'Nobody::Has::This', version => '1.2' });
    is($exit, 0, 'a provider that is not found exits 0');
    like($said, qr/^Aye::Lib needs Nobody::Has::This 1\.2 or later installed before it is configured, or beside it as a sibling directory\.$/m,
        'and prints its name and floor');
}

{
    my ($exit, $said) = configure({ name => 'Needy::Lib' });
    is($exit, 0, 'a dependency of a provider that is not found exits 0');
    like($said, qr/^Aye::Lib needs Gone::Lib 2 or later installed .* Needy::Lib asks for it\.$/m, 'and is named with the provider that asked for it');
}

{
    my ($exit, $said) = Fixture::child($dir, sub {
        @INC = ($prefix, @INC);
        my $args = Fixture::as_new_makemaker(sub { ExtUtils::Configure::arguments(NAME => 'Aye::Lib',
            uses => [ { name => 'Nobody::Has::This', optional => 1 }, { name => 'Bee::Lib', optional => 1 } ]) });
        print 'missing:', ExtUtils::Configure->answer('Nobody::Has::This')->{found}, "\n";
        print 'found:', ExtUtils::Configure->answer('Bee::Lib')->{found}, "\n";
        print 'required:', join(',', sort keys %{ $args->{CONFIGURE_REQUIRES} }), "\n";
        print 'inc:', $args->{INC}, "\n";
    });
    is($exit, 7, 'an optional provider that is not found is not the end');
    like($said, qr/^missing:0$/m, 'its answer is no');
    like($said, qr/^found:1$/m, 'and that of one that was found is yes');
    like($said, qr/^required:ExtUtils::Configure,ExtUtils::MakeMaker$/m, 'and neither is asked for at configure');
    like($said, qr/^inc:-I\Q$at\E$/m, "and the found one's directory is in INC");
}

ok(!eval { ExtUtils::Configure::arguments(NAME => 'Aye::Lib', uses => [ { version => 1 } ]); 1 }, 'an entry with no name dies');

done_testing;
