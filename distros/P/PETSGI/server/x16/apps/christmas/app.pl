use strict;
use warnings;
use PETSGI;
use PETSGI::Page qw(page theme heading rule text status item cursor_menu go back);
use PETSGI::App::X16Catalog ();
use PETSGI::App::X16Package ();
use PETSGI::Target::X16::Music ();

my $root=$ENV{PETSGI_CHRISTMAS_ROOT};
my %catalog=eval { PETSGI::App::X16Catalog::pages(
    root=>$ENV{PETSGI_X16FILES_ROOT},home=>'menu',featured=>{railgunner=>'rail'}) };
if ($@) { warn "Christmas catalog unavailable: $@"; }
my $unavailable=sub {page {
    text 'CATALOG NOT AVAILABLE';
    cursor_menu({},item(label=>'B/LEFT  Christmas home',to=>back(page=>'menu')));
}};
$catalog{menu} //= $unavailable;
$catalog{rail} //= $unavailable;
my $catalog_menu=delete $catalog{menu};
delete @catalog{qw(minimum_loader hello)};
my %pages=(%catalog,catalog=>$catalog_menu);
# Apply the theme only within this application. Normal catalog clients are
# unchanged; returned binary PRGs never acquire presentation metadata.
for my $name (keys %pages) {
    my $handler=$pages{$name};
    $pages{$name}=sub {
        my $p=$handler->(@_);
        $p->{theme}='christmas' if ref $p eq 'HASH' && $p->{cursor_menu};
        return $p;
    };
}

my $back_home = sub { item(label=>'B/LEFT  Christmas home',to=>back(page=>'menu')) };
my $home = sub {
    page {
        theme 'christmas';
        heading 'WELCOME TO THE CHRISTMAS NETWORK!';
        text 'NATIVE APPLICATIONS FROM A PERL CGI SERVER';
        rule;
        status 'CHOOSE A PROGRAM';
        cursor_menu({},
            item(label=>'Space CmdrX16 Christmas Pinball',to=>go(page=>'pinball')),
            item(label=>'Jingle Bells - BASIC music',to=>go(page=>'jingle')),
            item(label=>'Carol of the Bells',to=>go(page=>'carol')),
            item(label=>'Rail Gunner',to=>go(page=>'rail')),
            item(label=>'Browse X16 Files',to=>go(page=>'catalog')),
            item(label=>'The Nativity - Luke 2',to=>go(page=>'nativity')),
            item(label=>'About PETSGI',to=>go(page=>'about')),
            item(label=>'Quit to BASIC',key=>'Q'));
    };
};
$pages{minimum_loader}=4;
$pages{hello}=sub {page {text 'PETSGI CHRISTMAS NEEDS X16 LOADER 4';}};
$pages{menu}=$home;
for my $spec ([pinball=>'pb'],[carol=>'cb']) {
    my ($id,$prefix)=@$spec;
    my $manifest=eval { PETSGI::App::X16Package::manifest("$root/$id") };
    if ($manifest) {
        my %pkg=PETSGI::App::X16Package::pages("$root/$id",$prefix,'menu');
        @pages{keys %pkg}=values %pkg;
    }
    $pages{$id}=sub {
        page {
            theme 'christmas';
            heading $id eq 'pinball' ? 'SPACE CMDRX16 CHRISTMAS PINBALL' : 'CAROL OF THE BELLS';
            if ($id eq 'pinball') {
                text 'CHRISTMAS EDITION 1.0 - 65C02 / 8 MHZ / 2 MB RAM';
                text 'SPACE LAUNCHES. Z AND / FLIP. F2 STARTS A NEW GAME.';
                text 'M TOGGLES MUSIC. Q OR ESC RETURNS TO BASIC.';
            } else {
                text 'SHCHEDRYK - MYKOLA LEONTOVYCH';
                text 'CHOOSE A GENTLE BASIC MELODY OR THE ORIGINAL ROCK ARRANGEMENT';
                text 'Q OR ESC RETURNS TO BASIC.';
            }
            text 'FILES ARE INSTALLED IN A NEW DEVICE 8 DIRECTORY.';
            text 'ALLOW A FEW MINUTES. WAIT FOR EVERY FILE TO DOWNLOAD.';
            status $manifest ? scalar(@{$manifest->{files}}).' FILES READY TO DOWNLOAD' : 'PACKAGE NOT AVAILABLE';
            cursor_menu({},
                ($id eq 'carol' ? item(label=>'Play gentle melody',to=>go(page=>'carol-song')) : ()),
                ($manifest ? item(label=>$id eq 'carol' ? 'Download original rock audition' : 'Download and run',to=>go(page=>"install-$prefix")) : ()),
                $back_home->());
        };
    };
}
$pages{jingle}=sub {
    my $bytes=PETSGI::Target::X16::Music::render(
        title=>'JINGLE BELLS - JAMES LORD PIERPONT',back=>'menu',
        notes=>PETSGI::Target::X16::Music::score(136,q(
            E4 E4 E4:2 E4 E4 E4:2 E4 G4 C4 D4 E4:4
            F4 F4 F4 F4 F4 E4 E4 E4 E4 D4 D4 E4 D4:2 G4:2
            E4 E4 E4:2 E4 E4 E4:2 E4 G4 C4 D4 E4:4
            F4 F4 F4 F4 F4 E4 E4 E4 E4 G4 G4 F4 D4 C4:4
        )));
    return \$bytes;
};
$pages{'carol-song'}=sub {
    my $bytes=PETSGI::Target::X16::Music::render(
        title=>'CAROL OF THE BELLS - MYKOLA LEONTOVYCH',
        playing=>'PLAYING CAROL OF THE BELLS',back=>'carol',
        notes=>PETSGI::Target::X16::Music::score(152,q(
            G4 F+4 G4 E4:2 G4 F+4 G4 E4:2 G4 F+4 G4 E4:2
            G4 F+4 G4 E4:2 B4 A4 B4 G4:2
            B4 A4 B4 G4:2 E5 D+5 E5 C5:2
            E5 D+5 E5 C5:2 G4 F+4 G4 E4:2
            G4 F+4 G4 E4:2 G4 F+4 G4 E4:4
        )));
    return \$bytes;
};
$pages{nativity}=sub {page {
    theme 'christmas'; heading 'THE NATIVITY OF OUR LORD'; text 'LUKE 2:1-20';
    text 'MARY LAID HER SON IN A MANGER IN BETHLEHEM.';
    text 'AN ANGEL ANNOUNCED THE BIRTH OF THE SAVIOR TO SHEPHERDS.';
    text 'THEY WENT TO SEE THE CHILD AND GLORIFIED GOD.';
    status 'MERRY CHRISTMAS!';
    cursor_menu({},$back_home->());
}};
$pages{readings}=$pages{nativity};
$pages{about}=sub {page {
    theme 'christmas'; heading 'PETSGI - PERL MEETS PETSCII';
    text 'A CGI-FIRST PERL APPLICATION FRAMEWORK.';
    text 'EACH PAGE IS A NATIVE PROGRAM GENERATED ON THE SERVER.';
    text 'BRETT ESTRADE / OODLER';
    status 'BETA SOFTWARE - MERRY CHRISTMAS!';
    cursor_menu({},$back_home->());
}};
PETSGI->run_x16_pages(%pages);
1;
