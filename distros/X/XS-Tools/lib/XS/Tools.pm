package XS::Tools;
use strict;
use warnings;
our $VERSION = 1.06;
use XSLoader;
require Exporter;
our @ISA = qw(Exporter);
our @EXPORT = qw(get_local_ip cur_time add_time fmt_time diff_time unix_to_time time_to_unix);       
#our @EXPORT_OK = qw(get_local_ip cur_time add_time fmt_time diff_time unix_to_time time_to_unix);
XSLoader::load('XS::Tools', $VERSION);
1;

__END__

=pod

=encoding utf8

=head1 NAME

XS::Tools - XS::Tools - C/XS 实现的高效的小工具小函数集

=head1 DESCRIPTION

B<XS::Tools>全部用C/XS/纯c语言开发函数，快速高效，同时支持多线程。

=head1 SYNOPSI

 use XS::Tools qw(:all);
 
 my $ip = get_local_ip();
 my $now  = cur_time();
 my $new1 = add_time($now,'-10D');
 my $new2 = add_time($now,'+24h');
 my $new3 = fmt_time('YYYY-MM-DD 00:00:00', $now);
 
 my $t1 = '2026-01-02 12:00:00';
 my $t2 = '2026-01-01 00:00:00';


 
 my $s = diff_time($t1,$t2);            #129600
 my $s = diff_time($t1,$t2,'s');        #129600
 my $s = diff_time($t1,$t2,'m');        #2160
 my $s = diff_time($t1,$t2,'h');        #36
 my $s = diff_time($t1,$t2,'D');        #1
 my $s = diff_time($t1,$t2,'M');        #0
 
 my $t = time_to_unix($t1);             #1767355200
 my $t3= unix_to_time($t);              #2026-01-02 12:00:00


=cut

