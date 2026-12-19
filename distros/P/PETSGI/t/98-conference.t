use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use PETSGI::App::Conference;
use PETSGI::Target::PET40;
use PETSGI::Target::X16;
use PETSGI::Test::PETdiskMax;
use PETSGI::Adapter::X16Files;
use PETSGI::Binding::Meatloaf;
use PETSGI::Request;
use Digest::SHA qw(sha256_hex);
my $root = tempdir(CLEANUP => 1);
my $raw = "\x01\x04\x07\x04\x0a\x00\x80\x00\x00\x00";
open my $f, '>:raw', "$root/TEST.PRG" or die $!;
print {$f} $raw;
close $f;
my $pet = PETSGI::App::Conference->new(root => $root,
    template => 'server/conference/about.txt', target => PETSGI::Target::PET40->new);
my $mock = PETSGI::Test::PETdiskMax->new(app=>$pet);
is_deeply [$mock->directory], [qw(ABOUT.PRG BIRTHDAY.PRG HELLO.PRG NOW.PRG PCCDEMO.PRG STATUS.SEQ TEST.PRG)], 'shared directory';
is $mock->load('TEST.PRG'), $raw, 'static bytes unchanged';
for my $name (qw(ABOUT.PRG BIRTHDAY.PRG HELLO.PRG NOW.PRG PCCDEMO.PRG)) {
    my $body=$mock->load($name);
    is unpack('v', $body), 0x0401, "$name PET address";
}
my $x16=PETSGI::App::Conference->new(root=>$root,
    template=>'server/conference/about.txt', target=>PETSGI::Target::X16->new);
my %pages=PETSGI::Adapter::X16Files::pages($x16);
local $PETSGI::Reader::full_screen=1;
my $screen=$pages{menu}->();
ok $screen->{full_reader}, 'full-screen directory';
my $hello=$pages{resolve}->('f_'.substr(sha256_hex('HELLO.PRG'),0,24));
is unpack('v', $$hello), 0x0801, 'same view X16 address';
like $$hello, qr/HELLO FROM PETSGI/, 'same application content';
my $ml=PETSGI::Binding::Meatloaf->new(target=>'x16');
is $ml->normalize(method=>'GET',path=>'/')->target,'x16','Meatloaf target configurable';
my $program = PETSGI::BASIC::Program->new(start=>0x0401)
    ->print_line(10, 'A "QUOTED" VALUE');
like $program->source, qr/CHR\$\(34\)/, 'quote rendered as explicit character';
for my $i (1..60) {
    open my $local, '>:raw', sprintf("$root/FILE%02d.PRG",$i) or die $!;
    print {$local} "\\x01\\x08\\x07\\x08\\x0a\\x00\\x80\\x00\\x00\\x00";
    close $local;
}
my $long=$pages{menu}->();
is scalar(@{$long->{choices}}),54,'full-screen page holds 54 rows';
ok $long->{next},'next page provided';
my $second=$pages{resolve}->($long->{next});
ok @{$second->{choices}} > 0,'second page lists remaining entries';
ok $second->{previous},'previous page provided';
done_testing;
