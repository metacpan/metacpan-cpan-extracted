use strict;
use warnings;
use Test::More;
use File::Temp qw/tempdir/;
use Cwd ();
use Module::Build::Pluggable::Repository;

subtest '_is_valid_url' => sub {
    for my $url (
        'git://github.com/tokuhirom/Module-Build-Pluggable.git',
        'https://github.com/tokuhirom/Module-Build-Pluggable.git',
        'ssh://git@github.com/tokuhirom/Module-Build-Pluggable.git',
    ) {
        ok(Module::Build::Pluggable::Repository::_is_valid_url($url), $url);
    }
    for my $url (
        'hub:KES777/Devel-DebugHooks',
        'github.com:tokuhirom/Module-Build-Pluggable.git',
        '/path/to/repo.git',
    ) {
        ok(!Module::Build::Pluggable::Repository::_is_valid_url($url), $url);
    }
};

subtest '_find_repo' => sub {
    my $orig = Cwd::getcwd();
    my $dir = tempdir(CLEANUP => 1);
    chdir $dir or die $!;
    mkdir '.git';
    my $find = sub {
        my $url = shift;
        Module::Build::Pluggable::Repository::_find_repo(sub {
            "* remote origin\n  Fetch URL: $url\n  URL: $url\n"
        });
    };
    is($find->('git@github.com:tokuhirom/Foo.git'), 'git://github.com/tokuhirom/Foo.git');
    is($find->('https://github.com/tokuhirom/Foo.git'), 'https://github.com/tokuhirom/Foo.git');
    my $alias = $find->('hub:KES777/Devel-DebugHooks');
    ok(!Module::Build::Pluggable::Repository::_is_valid_url($alias), 'ssh alias is rejected');
    chdir $orig;
};

done_testing;
