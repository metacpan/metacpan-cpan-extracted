use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

# 白雪ひめ is the princess of the Blue Sky Kingdom.
my (undef, $hime) = Acme::PrettyCure->girls('HappinessCharge');
is $hime->human_name, '白雪ひめ',                           'her name';
is $hime->full_name,  'ヒメルダ・ウインドウ・キュアクイーン・オブ・ザ・ブルースカイ', 'her full name';
my ($megumi, undef, $yuko, $iona) = Acme::PrettyCure->girls('HappinessCharge');
ok !$_->can('full_name'), $_->human_name . ' has none' for $megumi, $yuko, $iona;

done_testing;
