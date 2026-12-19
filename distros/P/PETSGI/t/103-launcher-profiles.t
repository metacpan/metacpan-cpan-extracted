use strict;
use warnings;
use Test::More;
my $base='client/x16/serialcard';
for my $app (qw(hello-world catalog x16files wikipedia pod readings conference christmas santa talk guestbook)) {
    open my $fh,'-|',$^X,"$base/configure-loader.pl",$app,"$base/loader.p8" or die $!;
    local $/; my $s=<$fh>;
    ok close($fh), "$app profile generated";
    like $s,qr{str default_url = "http://89\.40\.31\.51/cgi-bin/x16/serialcard/\Q$app\E\.cgi"}, "$app matches its CGI";
    like $s,qr/str app_title = "[^"]+"/, "$app has welcome title";
    like $s,qr/const bool forms_enabled = @{[($app eq 'santa' || $app eq 'guestbook')?'true':'false']}/, "$app form behavior retained";
    is(($s =~ /^%option no_sysinit/m ? 1 : 0), ($app eq 'santa' || $app eq 'christmas' || $app eq 'guestbook' ? 1 : 0), "$app sysinit behavior retained");
}
done_testing;
