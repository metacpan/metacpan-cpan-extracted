use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use Config;
use PETSGI::BrowserInfo qw(browser_request);
my %normal=(REQUEST_METHOD=>'GET',HTTP_ACCEPT=>'text/html,application/xhtml+xml;q=0.9,*/*;q=0.8');
ok browser_request(\%normal),'browser navigation';
ok browser_request({%normal,REQUEST_METHOD=>'HEAD'}),'browser HEAD';
for my $delta (
    {QUERY_STRING=>'file=HELLO.PRG&l=1'},
    {QUERY_STRING=>'page=menu'},
    {PATH_INFO=>'/HELLO.PRG'},
    {HTTP_ACCEPT=>'*/*'},
    {HTTP_ACCEPT=>'application/octet-stream'},
    {HTTP_ACCEPT=>'text/html;q=0,*/*;q=1'},
    {HTTP_X_PETSGI_LOADER=>4},
    {REQUEST_METHOD=>'PUT'},
    {REQUEST_METHOD=>'POST'},
) {
    ok !browser_request({%normal,%$delta}), 'unchanged protocol: '.join('=',%$delta);
}
{
    local %ENV=(%ENV,%normal,HTTP_HOST=>'89.40.31.51',SCRIPT_NAME=>'/cgi-bin/pet40/petdisk-max/santa.cgi');
    delete @ENV{qw(QUERY_STRING HTTP_X_PETSGI_LOADER PATH_INFO)};
    open my $fh,'-|',$^X,'-Ilib','-MPETSGI::BrowserInfo=browser_info','-e',
        'browser_info(title=>q{<Santa>},description=>q{Read-only},platform=>q{pet40},device=>9,program=>q{SANTA})' or die $!;
    my $out=do {local $/; <$fh>};close $fh;
    like $out,qr{Content-Type: text/html}i,'HTML CGI response';
    like $out,qr{&lt;Santa&gt;},'title escaped';
    like $out,qr{9,89\.40\.31\.51/cgi-bin/pet40/petdisk-max/santa\.cgi},'correct disk mapping';
    like $out,qr{LOAD"SANTA",9},'correct BASIC instructions';
    like $out,qr{https://metacpan\.org/dist/PETSGI},'CPAN link';
    like $out,qr{https://github\.com/oodler577/p5-PETSGI},'source link';
}
{
    local %ENV=(%ENV,%normal,HTTP_HOST=>'89.40.31.51',SCRIPT_NAME=>'/cgi-bin/pet40/petdisk-max/santa-write.cgi');
    delete @ENV{qw(QUERY_STRING HTTP_X_PETSGI_LOADER PATH_INFO)};
    open my $fh,'-|',$^X,'-Ilib','-MPETSGI::BrowserInfo=browser_info','-e',
        'browser_info(title=>q{Santa},description=>q{Writable},platform=>q{pet40},device=>9,program=>q{SANTA},writable=>1)' or die $!;
    my $out=do {local $/; <$fh>};close $fh;
    like $out,qr{petdisk-max-0\.1\.0-beta\.2/VICE-PETdisk-MAX-win64\.zip},'write beta download';
    like $out,qr{PETSGI-SANTA-WRITE\.bat},'write batch file';
    like $out,qr{PETDISK-WRITE\.CFG},'write config';
    like $out,qr{LOAD"SANTA",9},'write BASIC commands';
    unlike $out,qr{PETSGI-FIRMWARE\.bat},'no read-only startup instructions';
}
{
    local %ENV=(%ENV,%normal,HTTP_HOST=>'89.40.31.51',SCRIPT_NAME=>'/cgi-bin/pet40/petdisk-max/guestbook.cgi');
    delete @ENV{qw(QUERY_STRING HTTP_X_PETSGI_LOADER PATH_INFO)};
    open my $fh,'-|',$^X,'cgi-bin/pet40/petdisk-max/guestbook.cgi' or die $!;
    my $html=do {local $/; <$fh>};close $fh;
    like $html,qr{PETSGI-GUESTBOOK\.bat},'PET Guestbook launcher';
    like $html,qr{PETDISK-GUESTBOOK\.CFG},'PET Guestbook config';
    like $html,qr{LOAD"GUESTBOOK",8},'guestbook BASIC instructions';
    like $html,qr{cgi-bin/web/guestbook\.cgi},'guestbook live browser view';
    like $html,qr{cgi-bin/x16/serialcard/guestbook\.cgi},'X16 alternate client';
    unlike $html,qr{PETSGI-SANTA-WRITE\.bat},'dedicated Guestbook setup';
}
# The HTML setup page must not need SQLite (or a configured database).
{
    my $blocked=tempdir(CLEANUP=>1);
    open my $f,'>',File::Spec->catfile($blocked,'DBI.pm') or die $!;
    print {$f} "die 'DBI intentionally unavailable';\n";close $f or die $!;
    local $ENV{PERL5LIB}=join($Config{path_sep},$blocked,grep {defined && length} $ENV{PERL5LIB});
    for my $path (qw(
        cgi-bin/pet40/petdisk-max/santa.cgi
        cgi-bin/pet40/petdisk-max/santa-write.cgi
        cgi-bin/pet40/petdisk-max/guestbook.cgi
        cgi-bin/x16/serialcard/santa.cgi
        cgi-bin/x16/serialcard/guestbook.cgi
    )) {
        local %ENV=(%ENV,%normal,HTTP_HOST=>'89.40.31.51',SCRIPT_NAME=>"/$path");
        delete @ENV{qw(QUERY_STRING HTTP_X_PETSGI_LOADER PATH_INFO)};
        open my $fh,'-|',$^X,$path or die $!;
        my $html=do {local $/; <$fh>};
        ok close($fh), "$path HTML works without DBI";
        like $html,qr{Content-Type: text/html}i,"$path serves setup HTML without DBI";
    }
}
{
    local %ENV=(%ENV,%normal,HTTP_HOST=>'petsgi.org',HTTPS=>'on',
       SCRIPT_NAME=>'/ML/C128/SANTA.CGI',PETSGI_SHORT_URL=>'/ml/c128/santa');
    delete @ENV{qw(QUERY_STRING HTTP_X_PETSGI_LOADER PATH_INFO)};
    open my $fh,'-|',$^X,'-Ilib','-MPETSGI::BrowserInfo=browser_info','-e',
        'browser_info(title=>"Santa",description=>"Demo",platform=>"meatloaf",target_id=>"c128",view=>"santa",native_forms=>1)' or die $!;
    my $out=do {local $/; <$fh>};close $fh;
    like $out,qr{LOAD"HTTP://PETSGI[.]ORG/ML/C128/SANTA},'short HTTP hardware command from HTTPS';
    like $out,qr{href="/c128/meatloaf/index.html"},'site-root guide link';
    like $out,qr{href="/cgi-bin/web/santa[.]cgi"},'browser list still links';
    unlike $out,qr{href="/ml/c128/santa/cgi-bin},'no bogus alias-relative path';
}
# Demo aliases must follow the portal catalog, and disappear on private hosts.
{
    require JSON::PP;
    open my $catalog,'<:raw','web/applications.json' or die $!;
    my $apps=JSON::PP::decode_json(do {local $/; <$catalog>})->{apps};
    my $sqlite=eval { require DBI; require DBD::SQLite; 1 };
    for my $app (grep {$_->{shortcode}} @$apps) {
        next if !$sqlite && $app->{view};
        my $unit=$app->{platform} eq 'x16/meatloaf' ? 10 : 8;
        my $path="cgi-bin/$app->{cgi}";
        my $code=$app->{shortcode};
        for my $demo (0,1) {
            local %ENV=(%ENV,%normal,HTTP_HOST=>'petsgi.org',SCRIPT_NAME=>"/$path",
                PETSGI_DEMO_SHORTCODES=>$demo);
            delete @ENV{qw(QUERY_STRING HTTP_X_PETSGI_LOADER PATH_INFO)};
            open my $fh,'-|',$^X,$path or die $!;
            my $html=do {local $/; <$fh>};
            ok close($fh), "$path browser guide";
            if ($demo) { like $html,qr/LOAD"ML:\Q$code\E",$unit\nRUN/,"$code uses the reference unit" }
            else { unlike $html,qr/LOAD"ML:/,"$path omits aliases on private hosts" }
        }
    }
}
done_testing;
