# The pre-push hook, without pre-commit
use v5.38;
use Test2::V0;
use Cwd qw(getcwd);
use File::Copy qw(copy);
use File::Temp ();

skip_all 'no hook in the distribution' unless -f 'hooks/test2-mutation.sh';
skip_all 'no git' unless `git --version 2>/dev/null`;

my $home   = getcwd();
my $dir    = File::Temp->newdir;
local %ENV = %ENV;
delete @ENV{ grep { /\A(?:GIT|PRE_COMMIT)_/ } keys %ENV };
$ENV{PATH}     = "$dir:$home/hooks:$ENV{PATH}";
$ENV{PERL5LIB} = join ':', map { m{^/} ? $_ : "$home/$_" } grep { !ref } @INC;
copy 'script/test2-mutation', "$dir/test2-mutation" or die $!;
chmod 0755, "$dir/test2-mutation" or die $!;
symlink $^X, "$dir/perl" or die $!;
chdir $dir or die $!;

my sub git (@args) { system('git', @args) == 0 or die "git @args failed" }

my sub write_file ($path, $text) {
    open my $out, '>', $path or die "$path: $!";
    print $out $text;
    close $out or die "$path: $!";
}

my sub hook ($args = '') {
    my $output = `test2-mutation.sh $args lib/My.pm 2>&1`;
    return [ $? >> 8, $output ];
}

$ENV{GIT_CONFIG_GLOBAL} = '/dev/null';
git qw(init -q);
git qw(config user.name Test);
git qw(config user.email test@example.org);
mkdir 'lib' or die $!;
mkdir 't' or die $!;
my $module = <<'PERL';
package My; use v5.38;
sub first ($n) { return $n + 1 }
sub second ($n) { return $n > 4 }
1;
PERL
write_file 'lib/My.pm', $module;
write_file 't/my.t', "use v5.38; use Test2::V0; use My; ok My::second(6); ok !\$ENV{GIT_DIR}; done_testing;\n";
git qw(add .);
git qw(commit -qm first);
write_file 'lib/My.pm', $module =~ s/> 4/> 5/r;
git qw(add .);
git qw(config color.ui always);
git qw(config diff.external false);
git qw(config diff.noprefix true);
git qw(config diff.mnemonicPrefix true);

is hook(), [ 0, match qr/2 mutants: 1 killed, 1 survived/ ], 'only the staged line';
{
    local $ENV{PRE_COMMIT_REMOTE_NAME} = 'origin';
    is hook('--bad'), [ 0, match qr/nothing to compare/ ], 'first push';
}

git qw(commit -qm second);
chomp($ENV{PRE_COMMIT_FROM_REF} = `git rev-parse HEAD^`);
chomp($ENV{PRE_COMMIT_TO_REF} = `git rev-parse HEAD`);
is hook('--jobs 1'), [ 0, match qr/2 mutants: 1 killed, 1 survived/ ], 'the push passes';
{
    local $ENV{GIT_DIR} = "$dir/.git";
    is hook(), [ 0, match qr/2 mutants/ ], 'the tests do not get the repository of the push';
}
is hook('--strict -v'), [ 1, match qr/^lib\/My.pm:.* killed$/m ], 'strict, with an option';
is hook('-v --strict'), [ 2, match qr/Unknown option: strict/ ], 'strict has to come first';
{
    local $ENV{PRE_COMMIT_TO_REF} = $ENV{PRE_COMMIT_FROM_REF};
    is hook('--bad'), [ 0, match qr/not checked out/ ], 'another branch';
}

write_file 't/my.t', "die qq(broken test\\n);\n";
is hook(), [ 2, match qr/broken test/ ], 'a test fails without a mutation';
write_file 'test2-mutation', "#!/bin/sh\necho '2 mutants: 1 killed, 1 survived.'\necho 'cannot start'\nexit 1\n";
is hook(), [ 1, match qr/cannot start/ ], '1 without a summary at the end';

chdir $home or die $!;
done_testing;
