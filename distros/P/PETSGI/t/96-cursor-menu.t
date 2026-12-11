use strict;
use warnings;
use Test::More;
use PETSGI::Page qw(page item cursor_menu text go back text_template);
use PETSGI::Target::X16 ();
use PETSGI::Target::PET40;
use PETSGI::Target::C64;
use File::Temp qw(tempfile);

my $back = item(label => 'Back', to => back(page => 'parent'));
my $build = sub {
    cursor_menu({selected => 2}, item(label => 'Title', to => go(page => 'title')), $back);
};
my $description = page { text 'GAMES'; $build->() };
my $x16 = PETSGI::Target::X16::render($description);
for my $target (PETSGI::Target::PET40->new, PETSGI::Target::C64->new) {
    my $prg = $target->render($description, action => sub { return qq{PRINT "$_[0]":END} });
    is unpack('v', $prg), $target->basic_start, $target->id . ' BASIC address';
    like $prg, qr/\xc7\(145\).*\xc7\(17\).*\xc7\(157\).*\xc7\(13\)/s,
        $target->id . ' supports the same cursor keys';
    like $prg, qr/"TITLE".*"PARENT"/si, $target->id . ' generates both actions';
}
like $x16, qr/\xc7\(145\).*\xc7\(17\).*\xc7\(157\).*\xc7\(13\)/s, 'X16 supports the same cursor keys';
like $x16, qr/M\xb22/, 'restores the requested selected row';
like $x16, qr/D\$\xb2"parent"/, 'X16 retains the server destination';
SKIP: {
    skip 'Template Toolkit is optional', 1 unless eval { require Template; 1 };
    my ($template, $path) = tempfile(UNLINK => 1);
    print {$template} "[% heading %]\n";
    close $template;
    my $rendered = page { text_template($path, heading => 'GAMES'); $build->() };
    is PETSGI::Target::X16::render($rendered), $x16, 'template and inline text generate identical PRGs';
}
done_testing;
