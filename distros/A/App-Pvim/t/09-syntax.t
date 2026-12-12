use 5.010;
use strict;
use warnings;
use Test::More;
use FindBin;
require "$FindBin::Bin/../pvim";
sub style {
    my ($spans,$col)=@_;
    for (@$spans) {return $_->[2] if $_->[0]<=$col && $_->[1]>$col}
    return '';
}
my $line=q{<style>.notice { color: navy }</style><SCRIPT type='application/ld+json'>{"key":true}</SCRIPT><p>x</p>};
my $spans=PVim::Syntax::scan('html',$line,{});
for my $case (['.notice','name'],['color','key'],['key','key'],['true','keyword'],['<p','tag']) {
    is(style($spans,index($line,$case->[0])),$case->[1],"HTML region $case->[0]");
}
my $input="<script type=\"application/json\">\n{\"key\": 4}\n</script>\n";
open my $f,'<',\$input or die $!;
my $b=PVim::Store->load(undef,$f);
my $e=PVim::Editor->new($b);
$e->ex('setlocal syntax=html');
sub body {my ($rows)=PVim::Syntax::viewport($b,'html',1,2); style($rows->{1},2)}
is(body(),'key','jump into JSON body');
$b->begin; $b->set_line(0,'<script>'); $b->commit;
is(body(),'string','edit type changes body language');
$b->undo(0); is(body(),'key','undo restores JSON state');
my $s={};
PVim::Syntax::scan('perl',q{my $s = <<'SQL';},$s);
is(style(PVim::Syntax::scan('perl','# sql',$s),1),'string','heredoc body');
PVim::Syntax::scan('perl','SQL',$s);
is(style(PVim::Syntax::scan('perl','say q{#}; # comment',$s),10),'comment','heredoc ended');
my $paint=PVim::Syntax::paint("\t\eabc",[[1,3,'string']],8,9,4);
$paint =~ s/\e\[\d+m//g;
is($paint,'1B>a','safe byte display and horizontal clipping');
for my $c (['bash','echo x#y # ok',9,'comment'],['yaml','field: &ref',7,'name'],['javascript','const a',0,'keyword']) {
    is(style(PVim::Syntax::scan($c->[0],$c->[1],{}),$c->[2]),$c->[3],$c->[0]);
}
for my $case (['launch.BAT','dosbatch'],['launch.cmd','dosbatch'],
              ['build.ps1','ps1'],['module.psm1','ps1'],['manifest.psd1','ps1']) {
    is(PVim::Syntax::detect({path => $case->[0]}), $case->[1], "detect $case->[0]");
}
for my $case (
    ['dosbatch', '@REM comment', 'REM', 'comment'],
    ['dosbatch', 'set var=%~dp0', '%~dp0', 'name'],
    ['dosbatch', 'echo "hello & goodbye"', 'goodbye', 'string'],
    ['ps1', 'Write-Output $env:USERNAME # log', 'Write-Output', 'keyword'],
    ['ps1', 'Write-Output $env:USERNAME # log', 'USERNAME', 'name'],
    ['ps1', 'Write-Output "# literal" # comment', '# literal', 'string'],
) {
    my ($lang, $line, $token, $kind) = @$case;
    is(style(PVim::Syntax::scan($lang, $line, {}), index($line, $token)), $kind, "$lang $token");
}
my $ps = {};
PVim::Syntax::scan('ps1', '<# begin', $ps);
is(style(PVim::Syntax::scan('ps1', 'end #> Write-Output', $ps), 8), 'keyword', 'PowerShell block comment ends');
done_testing;
