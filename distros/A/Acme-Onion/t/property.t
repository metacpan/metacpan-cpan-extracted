use strict;
use warnings;

# Skipped without the libraries: the other tests of this distribution only need Test::More
BEGIN {
    unless (eval { require Test2::V0; require Test2::Tools::FastCheck; 1 }) {
        require Test::More;
        Test::More::plan(skip_all => 'Test2::V0 and Test2::Tools::FastCheck are needed');
    }
}

use Test2::V0;
no utf8; # Test2::V0 turns it on: the file names here are bytes
use Test2::Tools::FastCheck;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use Acme::Onion;

my $hook = $INC[-1];

sub load_module {
    my ($stem, $upgrade) = @_;
    utf8::downgrade($stem); # the generated string may be flagged: write the file by its bytes
    my $dir = tempdir(CLEANUP => 1);
    make_path("$dir/Nested");
    open my $fh, '>', "$dir/$stem.🧅" or die $!;
    print {$fh} "'$stem';";
    close $fh or die $!;

    my $file = "$stem.pm";
    if ($upgrade) {
        utf8::decode($file);
        utf8::upgrade($file);
        utf8::upgrade($dir);
    }
    local @INC = ($dir, $hook);
    local $INC{$file};
    delete $INC{$file};
    return require $file;
}

my $stem = fc->tuple(
    fc->boolean,
    fc->string(unit => fc->constant_from('a', 'Z', '0', '_', "\xc3\xa9"), max_length => 8),
)->map(sub { ($_[0][0] ? 'Nested/' : '') . "A$_[0][1]" });

# require remembers what it loaded (under the bytes of the name): each case has its own name
my $serial = 0;

property 'an onion module loads, however Perl stores the name' => [ $stem, fc->boolean ], sub {
    my ($name, $upgrade) = @_;
    $name .= '_' . ++$serial;
    ok load_module($name, $upgrade) eq $name;
};

done_testing;
