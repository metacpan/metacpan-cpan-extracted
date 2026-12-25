use v5.36;
use Test2::V0;
use File::Find qw(find);

# Each module loads on its own, without relying on what the others import

my @modules;
find({ no_chdir => 1, wanted => sub { push @modules, $_ =~ s{^lib/}{}r if /\.pm\z/ } }, 'lib');

for my $module (sort @modules) {
    my $output = `$^X -Ilib -we 'require "$module"' 2>&1`;
    is $output, '', $module;
}

done_testing;
