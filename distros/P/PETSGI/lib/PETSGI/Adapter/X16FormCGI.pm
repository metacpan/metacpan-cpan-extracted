package PETSGI::Adapter::X16FormCGI;
use strict;
use warnings;
use CGI::Tiny;
use Dispatch::Fu;
use PETSGI::Target::X16;
# Opt-in adapter for form-capable applications. The existing GET-only
# X16CGI adapter and its response contract remain unchanged.
sub run {
    my ($class,%opt)=@_;
    cgi {
        my $c=$_; my $method=$c->method;
        my @p=@{$c->query_param_array('page')};
        my $page=$p[0]//'menu';
        my @units=$opt{meatloaf} ? @{$c->query_param_array('unit')} : ();
        my $unit=$units[0] // $opt{unit} // 10;
        my $supported=$opt{meatloaf} || (($c->header('X-PETSGI-Loader')//'') eq '4' &&
                     ($c->header('X-PETSGI-Forms')//'') eq '1');
        my $mode=dispatch {
            return 'method' unless $method =~ /\A(?:GET|HEAD|POST)\z/;
            return 'upgrade' unless $supported;
            return 'bad' if @p>1 || $page !~ /\A[a-z0-9_-]{1,31}\z/ ||
                ($opt{meatloaf} && (@units>1 || $unit !~ /\A(?:8|9|1[0-5])\z/));
            return $method eq 'POST'?'post':'get';
        } $c, on method=>sub{'method'},on upgrade=>sub{'upgrade'}, on bad=>sub{'bad'},on post=>sub{'post'},on get=>sub{'get'};
        my ($status,$body)=(200,'');
        if ($mode eq 'method') {($status,$body)=(405,"METHOD NOT ALLOWED\n")}
        elsif ($mode eq 'upgrade') {($status,$body)=(400,"USE ".($opt{client_name}//"PETSGI-SANTA.PRG")." (FORM LOADER)\n")}
        elsif ($mode eq 'bad') {($status,$body)=(400,"INVALID PAGE\n")}
        else {
            my $desc;
            if ($mode eq 'get') {$desc=$opt{get}->($page)}
            else {
                my $len=$c->content_length//0;
                if ($len !~ /\A[0-9]+\z/ || $len<1 || $len>254 || ($c->content_type//'') !~ /\Aapplication\/x-www-form-urlencoded(?:\s*;.*)?\z/i) {
                    ($status,$body)=(400,"INVALID FORM BODY\n");
                } else {
                    $c->set_request_body_limit(254);
                    my %fields; my $bad=length($c->body)!=$len;
                    for my $k (@{$c->body_param_names}) {
                        my $a=$c->body_param_array($k);
                        if (@$a!=1 || exists $fields{$k}) {$bad=1;last}
                        $fields{$k}=$a->[0];
                    }
                    if ($bad) {($status,$body)=(400,"INVALID FORM FIELDS\n")}
                    else {$desc=$opt{post}->($page,\%fields)}
                }
            }
            if ($status==200) {
                $body=$opt{meatloaf} ? $opt{render}->($desc,$unit) : $opt{render}->($desc);
                PETSGI::Target::X16::validate_prg($body,'basic',$opt{meatloaf}?5:4);
            }
        }
        $c->set_response_status($status);
        $c->add_response_header('Cache-Control'=>'no-store');
        $c->add_response_header(Allow=>'GET, HEAD, POST') if $status==405;
        $c->set_response_type($status==200?'application/octet-stream':'text/plain');
        $c->add_response_header('Content-Disposition'=>'attachment; filename="screen.prg"') if $opt{meatloaf} && $status==200;
        $c->add_response_header('Content-Length'=>length($body)) if $method eq 'HEAD';
        $c->render(data=>$body);
    };
}
1;
