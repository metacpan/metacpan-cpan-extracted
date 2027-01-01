use strict;
use warnings;
use Test::More;
my %slug=('hello-world'=>'hello', x16files=>'files', wikipedia=>'wiki', conference=>'conf');
my $base='client/x16/serialcard';
for my $app (qw(hello-world catalog x16files wikipedia pod readings conference christmas santa talk guestbook)) {
    open my $fh,'-|',$^X,"$base/configure-loader.pl",$app,"$base/loader.p8" or die $!;
    local $/; my $s=<$fh>;
    ok close($fh), "$app profile generated";
    my $route=$slug{$app}//$app;
    like $s,qr{str default_url = "http://petsgi[.]org/x16/\Q$route\E"}, "$app matches its short CGI route";
    like $s,qr/str app_title = "[^"]+"/, "$app has welcome title";
    like $s,qr/const bool forms_enabled = @{[($app eq 'santa' || $app eq 'guestbook')?'true':'false']}/, "$app form behavior retained";
    is(($s =~ /^%option no_sysinit/m ? 1 : 0), ($app eq 'santa' || $app eq 'christmas' || $app eq 'guestbook' ? 1 : 0), "$app sysinit behavior retained");
}
done_testing;
