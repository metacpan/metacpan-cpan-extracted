#!/usr/bin/env perl
# Makes lib/Acme/PrettyCure/Girl/<name>.pm for each girl of Acme::PrettyCure::Data that has no file
# yet. Run it after adding girls to the data:
#
#     perl -Ilib author/generate-girls.pl
#
# Each file is the class of one girl, so that she is a package of her own (indexed on CPAN, and
# loadable with `use Acme::PrettyCure::Girl::<name>`); her data stays in Acme::PrettyCure::Data. A file
# that is there is never written again: the girls with a gimmick of their own (CureFlower, CurePeace
# and so on) have methods added by hand to theirs. t/50_data.t checks that the files and the data
# agree.
use v5.44;
use utf8;
use FindBin;
use lib "$FindBin::Bin/../lib";
use Acme::PrettyCure::Data;

my $dir = "$FindBin::Bin/../lib/Acme/PrettyCure/Girl";

for my $name (Acme::PrettyCure::Data->girl_names) {
    my $file = "$dir/$name.pm";
    next if -e $file;
    my $isa    = Acme::PrettyCure::Data->girl($name)->{isa};
    my $parent = $isa ? "Acme::PrettyCure::Girl::$isa" : 'Acme::PrettyCure::Girl';
    open my $fh, '>', $file or die "$file: $!";
    print {$fh} <<~"EOF";
        # Made by author/generate-girls.pl. Her data is in Acme::PrettyCure::Data.
        use v5.44;
        use experimental qw(class);
        class Acme::PrettyCure::Girl::$name :isa($parent);
        EOF
    close $fh;
    say "made $file";
}
