use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure ();
use ExtUtils::Configure::Provider ();

my $prefix = Fixture::dist();
Fixture::installed_record($prefix, 'Link::Thing', link => 1);
Fixture::installed_record($prefix, 'Table::Thing');
my $link  = ExtUtils::Configure::Provider::find('Link::Thing', inc => [$prefix], no_sibling => 1);
my $table = ExtUtils::Configure::Provider::find('Table::Thing', inc => [$prefix], no_sibling => 1);

for my $os (qw(MSWin32 cygwin msys android)) {
    ok(!eval { ExtUtils::Configure::Provider::library($link, os => $os, inc => [$prefix]); 1 },
        "$os: a provider to link against whose library is nowhere dies");
    like(Fixture::slashed($@), qr/on $os a consumer of Link::Thing links against its library, and none of .*Thing.* was found in: \Q$prefix\E\/auto\/Link\/Thing/,
        'and the sentence has the name, the files looked for and the directories');
    is(ExtUtils::Configure::Provider::library($table, os => $os, inc => [$prefix]), undef,
        "$os: a provider that hands over a table has no library to find");
}

for my $os (qw(linux darwin freebsd solaris)) {
    is(ExtUtils::Configure::Provider::library($link, os => $os, inc => [$prefix]), undef, "$os: no library is looked for");
}

{
    local $ExtUtils::Configure::OS = 'MSWin32';
    local @INC = ($prefix, @INC);
    my $dir = Fixture::dist('lib/Cons/Thing.pm' => Fixture::module('Cons::Thing', '0.01'));
    ok(!eval { Fixture::in_dir($dir, sub { ExtUtils::Configure::arguments(NAME => 'Cons::Thing', uses => ['Link::Thing']) }); 1 },
        'and the call dies the same way');
    like($@, qr/consumer of Link::Thing links against its library/, 'with the sentence');
}

done_testing;
