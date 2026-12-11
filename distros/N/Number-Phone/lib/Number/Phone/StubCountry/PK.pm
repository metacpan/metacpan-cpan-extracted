# automatically generated file, don't edit



# Copyright 2026 David Cantrell, derived from data from libphonenumber
# http://code.google.com/p/libphonenumber/
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
package Number::Phone::StubCountry::PK;
use base qw(Number::Phone::StubCountry);

use strict;
use warnings;
use utf8;
our $VERSION = 1.20261210201220;

my $formatters = [
                {
                  'format' => '$1 $2 $3',
                  'leading_digits' => '[89]0',
                  'national_rule' => '0$1',
                  'pattern' => '(\\d{3})(\\d{3})(\\d{2,7})'
                },
                {
                  'format' => '$1 $2',
                  'leading_digits' => '1',
                  'pattern' => '(\\d{4})(\\d{5})'
                },
                {
                  'format' => '$1 $2',
                  'leading_digits' => '
            9(?:
              2[3-8]|
              98
            )|
            (?:
              2(?:
                3[2358]|
                4[2-4]|
                9[2-8]
              )|
              45[3479]|
              54[2-467]|
              60[468]|
              72[236]|
              8(?:
                2[2-689]|
                3[23578]|
                4[3478]|
                5[2356]
              )|
              9(?:
                22|
                3[27-9]|
                4[2-6]|
                6[3569]|
                9[25-7]
              )
            )[2-9]
          ',
                  'national_rule' => '(0$1)',
                  'pattern' => '(\\d{3})(\\d{6,7})'
                },
                {
                  'format' => '$1 $2',
                  'leading_digits' => '
            (?:
              2[125]|
              4[0-246-9]|
              5[1-35-7]|
              6[1-8]|
              7[14]|
              8[16]|
              91
            )[2-9]
          ',
                  'national_rule' => '(0$1)',
                  'pattern' => '(\\d{2})(\\d{7,8})'
                },
                {
                  'format' => '$1 $2',
                  'leading_digits' => '58',
                  'national_rule' => '(0$1)',
                  'pattern' => '(\\d{5})(\\d{5})'
                },
                {
                  'format' => '$1 $2',
                  'leading_digits' => '3',
                  'national_rule' => '0$1',
                  'pattern' => '(\\d{3})(\\d{7})'
                },
                {
                  'format' => '$1 $2 $3 $4',
                  'leading_digits' => '
            2[125]|
            4[0-246-9]|
            5[1-35-7]|
            6[1-8]|
            7[14]|
            8[16]|
            91
          ',
                  'national_rule' => '(0$1)',
                  'pattern' => '(\\d{2})(\\d{3})(\\d{3})(\\d{3})'
                },
                {
                  'format' => '$1 $2 $3 $4',
                  'leading_digits' => '[24-9]',
                  'national_rule' => '(0$1)',
                  'pattern' => '(\\d{3})(\\d{3})(\\d{3})(\\d{3})'
                }
              ];

my $validators = {
                'fixed_line' => '
          (?:
            (?:
              21|
              42
            )[2-9]|
            58[126]
          )\\d{7}|
          (?:
            2[25]|
            4[0146-9]|
            5[1-35-7]|
            6[1-8]|
            7[14]|
            8[16]|
            91
          )[2-9]\\d{6,7}|
          (?:
            2(?:
              3[2358]|
              4[2-4]|
              9[2-8]
            )|
            45[3479]|
            54[2-467]|
            60[468]|
            72[236]|
            8(?:
              2[2-689]|
              3[23578]|
              4[3478]|
              5[2356]
            )|
            9(?:
              2[2-8]|
              3[27-9]|
              4[2-6]|
              6[3569]|
              9[25-8]
            )
          )[2-9]\\d{5,6}
        ',
                'geographic' => '
          (?:
            (?:
              21|
              42
            )[2-9]|
            58[126]
          )\\d{7}|
          (?:
            2[25]|
            4[0146-9]|
            5[1-35-7]|
            6[1-8]|
            7[14]|
            8[16]|
            91
          )[2-9]\\d{6,7}|
          (?:
            2(?:
              3[2358]|
              4[2-4]|
              9[2-8]
            )|
            45[3479]|
            54[2-467]|
            60[468]|
            72[236]|
            8(?:
              2[2-689]|
              3[23578]|
              4[3478]|
              5[2356]
            )|
            9(?:
              2[2-8]|
              3[27-9]|
              4[2-6]|
              6[3569]|
              9[25-8]
            )
          )[2-9]\\d{5,6}
        ',
                'mobile' => '
          3(?:
            [0-2479]\\d|
            3[0-79]|
            55|
            64
          )\\d{7}
        ',
                'pager' => '',
                'personal_number' => '122\\d{6}',
                'specialrate' => '(900\\d{5})|(
          (?:
            2(?:
              [125]|
              3[2358]|
              4[2-4]|
              9[2-8]
            )|
            4(?:
              [0-246-9]|
              5[3479]
            )|
            5(?:
              [1-35-7]|
              4[2-467]
            )|
            6(?:
              0[468]|
              [1-8]
            )|
            7(?:
              [14]|
              2[236]
            )|
            8(?:
              [16]|
              2[2-689]|
              3[23578]|
              4[3478]|
              5[2356]
            )|
            9(?:
              1|
              22|
              3[27-9]|
              4[2-6]|
              6[3569]|
              9[2-7]
            )
          )111\\d{6}
        )',
                'toll_free' => '
          800\\d{5}(?:
            \\d{3}
          )?
        ',
                'voip' => ''
              };
my %areanames = ();
$areanames{en} = {"92518", "Islamabad\/Rawalpindi",
"928254", "Chagai",
"92532", "Gujrat",
"929226", "Kohat",
"929436", "Chitral",
"929425", "Bajaur\ Agency",
"922357", "Sanghar",
"92477", "Jhang",
"928224", "Zhob",
"929385", "Swabi",
"928434", "Mastung",
"928378", "Jhal\ Magsi",
"92514", "Islamabad\/Rawalpindi",
"929455", "Lower\ Dir",
"92535", "Gujrat",
"922447", "Nawabshah",
"922327", "Tharparkar",
"922427", "Naushero\ Feroze",
"92512", "Islamabad\/Rawalpindi",
"92257", "Dadu",
"928478", "Kharan",
"92676", "Vehari",
"928269", "K\.Abdullah\/Pishin",
"926063", "Layyah",
"92529", "Sialkot",
"929396", "Buner",
"925432", "Chakwal",
"92538", "Gujrat",
"928244", "Loralai",
"928334", "Sibi\/Ziarat",
"922973", "Badin",
"924572", "Pakpattan",
"922984", "Thatta",
"92998", "Kohistan",
"92534", "Gujrat",
"929325", "Malakand",
"928284", "Musakhel",
"92523", "Sialkot",
"92515", "Islamabad\/Rawalpindi",
"929445", "Upper\ Dir",
"922387", "Umerkot",
"929652", "South\ Waziristan",
"922978", "Badin",
"925422", "Narowal",
"929395", "Buner",
"928444", "Kalat",
"929632", "Tank",
"928324", "Bolan",
"922437", "Khairpur",
"92525", "Sialkot",
"92513", "Islamabad\/Rawalpindi",
"926047", "Rajanpur",
"928354", "Dera\ Bugti",
"926087", "Lodhran",
"92519", "Islamabad\/Rawalpindi",
"929692", "Lakki\ Marwat",
"928473", "Kharan",
"929446", "Upper\ Dir",
"928484", "Khuzdar",
"926068", "Layyah",
"92522", "Sialkot",
"929326", "Malakand",
"928373", "Jhal\ Magsi",
"928294", "Barkhan\/Kohlu",
"929426", "Bajaur\ Agency",
"92533", "Gujrat",
"929435", "Chitral",
"928384", "Jaffarabad\/Nasirabad",
"929922", "Abottabad",
"92524", "Sialkot",
"929225", "Kohat",
"92656", "Khanewal",
"92746", "Larkana",
"929952", "Haripur",
"929456", "Lower\ Dir",
"928562", "Awaran",
"922337", "Mirpur\ Khas",
"92716", "Sukkur",
"925442", "Jhelum",
"92539", "Gujrat",
"928234", "Killa\ Saifullah",
"929386", "Swabi",
"92528", "Sialkot",
"927262", "Shikarpur",
"922975", "Badin",
"929398", "Buner",
"929323", "Malakand",
"929443", "Upper\ Dir",
"928476", "Kharan",
"92687", "Rahim\ Yar\ Khan",
"924597", "Mianwali",
"92552", "Gujranwala",
"92217", "Karachi",
"925477", "Hafizabad",
"924537", "Bhakkar",
"92427", "Lahore",
"926065", "Layyah",
"92555", "Gujranwala",
"929664", "D\.I\.\ Khan",
"925439", "Chakwal",
"929383", "Swabi",
"929374", "Mardan",
"927234", "Ghotki",
"929228", "Kohat",
"929438", "Chitral",
"928262", "K\.Abdullah\/Pishin",
"929977", "Mansehra\/Batagram",
"929453", "Lower\ Dir",
"92573", "Attock",
"92558", "Gujranwala",
"928534", "Lasbela",
"92486", "Sargodha",
"92816", "Quetta",
"92626", "Bahawalpur",
"929659", "South\ Waziristan",
"92579", "Attock",
"92554", "Gujranwala",
"92496", "Kasur",
"92867", "Gwadar",
"929423", "Bajaur\ Agency",
"928376", "Jhal\ Magsi",
"924579", "Pakpattan",
"924547", "Khushab",
"92572", "Attock",
"928524", "Kech",
"925429", "Narowal",
"929639", "Tank",
"92616", "Multan",
"927224", "Jacobabad",
"929428", "Bajaur\ Agency",
"929433", "Chitral",
"929223", "Kohat",
"929699", "Lakki\ Marwat",
"928375", "Jhal\ Magsi",
"928554", "Panjgur",
"929388", "Swabi",
"92575", "Attock",
"929964", "Shangla",
"92646", "Dera\ Ghazi\ Khan",
"92667", "Muzaffargarh",
"929458", "Lower\ Dir",
"929467", "Swat",
"92578", "Attock",
"92553", "Gujranwala",
"92636", "Bahawalnagar",
"922976", "Badin",
"92417", "Faisalabad",
"92406", "Sahiwal",
"929929", "Abottabad",
"928475", "Kharan",
"926066", "Layyah",
"92227", "Hyderabad",
"929328", "Malakand",
"929448", "Upper\ Dir",
"925464", "Mandi\ Bahauddin",
"927269", "Shikarpur",
"925449", "Jhelum",
"929393", "Buner",
"92559", "Gujranwala",
"92574", "Attock",
"92466", "Toba\ Tek\ Singh",
"929959", "Haripur",
"928569", "Awaran",
"92447", "Okara",
"922974", "Badin",
"928448", "Kalat",
"922983", "Thatta",
"928328", "Bolan",
"926089", "Lodhran",
"928283", "Musakhel",
"92475", "Jhang",
"92254", "Dadu",
"928358", "Dera\ Bugti",
"92258", "Dadu",
"92472", "Jhang",
"922439", "Khairpur",
"929665", "D\.I\.\ Khan",
"928488", "Khuzdar",
"925466", "Mandi\ Bahauddin",
"924542", "Khushab",
"926064", "Layyah",
"92537", "Gujrat",
"926049", "Rajanpur",
"928243", "Loralai",
"928333", "Sibi\/Ziarat",
"929375", "Mardan",
"92255", "Dadu",
"927226", "Jacobabad",
"927235", "Ghotki",
"928433", "Mastung",
"928223", "Zhob",
"92474", "Jhang",
"922339", "Mirpur\ Khas",
"92566", "Sheikhupura",
"928298", "Barkhan\/Kohlu",
"92926", "Kurram\ Agency",
"928388", "Jaffarabad\/Nasirabad",
"928526", "Kech",
"928535", "Lasbela",
"928253", "Chagai",
"92517", "Islamabad\/Rawalpindi",
"92252", "Dadu",
"929966", "Shangla",
"92478", "Jhang",
"929462", "Swat",
"928238", "Killa\ Saifullah",
"928556", "Panjgur",
"92259", "Dadu",
"928536", "Lasbela",
"928525", "Kech",
"928258", "Chagai",
"927236", "Ghotki",
"927225", "Jacobabad",
"92527", "Sialkot",
"929376", "Mardan",
"928233", "Killa\ Saifullah",
"922329", "Tharparkar",
"922449", "Nawabshah",
"924532", "Bhakkar",
"928293", "Barkhan\/Kohlu",
"928374", "Jhal\ Magsi",
"925472", "Hafizabad",
"928383", "Jaffarabad\/Nasirabad",
"924592", "Mianwali",
"929965", "Shangla",
"928228", "Zhob",
"928555", "Panjgur",
"928438", "Mastung",
"92253", "Dadu",
"92916", "Peshawar\/Charsadda",
"922359", "Sanghar",
"928353", "Dera\ Bugti",
"922389", "Umerkot",
"928248", "Loralai",
"928338", "Sibi\/Ziarat",
"92479", "Jhang",
"928474", "Kharan",
"928483", "Khuzdar",
"929666", "D\.I\.\ Khan",
"92473", "Jhang",
"922429", "Naushero\ Feroze",
"928288", "Musakhel",
"925465", "Mandi\ Bahauddin",
"929972", "Mansehra\/Batagram",
"9258", "AJK\/FATA",
"928443", "Kalat",
"922988", "Thatta",
"928323", "Bolan",
"928267", "K\.Abdullah\/Pishin",
"929697", "Lakki\ Marwat",
"92443", "Okara",
"92422", "Lahore",
"928255", "Chagai",
"928528", "Kech",
"928386", "Jaffarabad\/Nasirabad",
"929424", "Bajaur\ Agency",
"92419", "Faisalabad",
"92868", "Gwadar",
"928296", "Barkhan\/Kohlu",
"926082", "Lodhran",
"92685", "Rahim\ Yar\ Khan",
"92223", "Hyderabad",
"92215", "Karachi",
"927228", "Jacobabad",
"928435", "Mastung",
"928558", "Panjgur",
"928225", "Zhob",
"929384", "Swabi",
"928236", "Killa\ Saifullah",
"92425", "Lahore",
"92864", "Gwadar",
"929373", "Mardan",
"92413", "Faisalabad",
"929968", "Shangla",
"927233", "Ghotki",
"926042", "Rajanpur",
"922432", "Khairpur",
"92229", "Hyderabad",
"924549", "Khushab",
"925427", "Narowal",
"92449", "Okara",
"929454", "Lower\ Dir",
"929637", "Tank",
"92557", "Gujranwala",
"92212", "Karachi",
"92682", "Rahim\ Yar\ Khan",
"928533", "Lasbela",
"92214", "Karachi",
"92663", "Muzaffargarh",
"92684", "Rahim\ Yar\ Khan",
"927267", "Shikarpur",
"92428", "Lahore",
"925447", "Jhelum",
"922332", "Mirpur\ Khas",
"929663", "D\.I\.\ Khan",
"928326", "Bolan",
"929957", "Haripur",
"928245", "Loralai",
"928446", "Kalat",
"928335", "Sibi\/Ziarat",
"92862", "Gwadar",
"928567", "Awaran",
"922985", "Thatta",
"929469", "Swat",
"929324", "Malakand",
"928285", "Musakhel",
"928486", "Khuzdar",
"929444", "Upper\ Dir",
"925468", "Mandi\ Bahauddin",
"92218", "Karachi",
"92669", "Muzaffargarh",
"92688", "Rahim\ Yar\ Khan",
"92865", "Gwadar",
"92424", "Lahore",
"928356", "Dera\ Bugti",
"929927", "Abottabad",
"922442", "Nawabshah",
"925463", "Mandi\ Bahauddin",
"922322", "Tharparkar",
"92228", "Hyderabad",
"924539", "Bhakkar",
"928336", "Sibi\/Ziarat",
"928445", "Kalat",
"928246", "Loralai",
"928325", "Bolan",
"92414", "Faisalabad",
"92863", "Gwadar",
"929394", "Buner",
"92662", "Muzaffargarh",
"92448", "Okara",
"92577", "Attock",
"922352", "Sanghar",
"92444", "Okara",
"928355", "Dera\ Bugti",
"924599", "Mianwali",
"92665", "Muzaffargarh",
"922986", "Thatta",
"92224", "Hyderabad",
"928485", "Khuzdar",
"928286", "Musakhel",
"92869", "Gwadar",
"92418", "Faisalabad",
"925479", "Hafizabad",
"929668", "D\.I\.\ Khan",
"929657", "South\ Waziristan",
"928385", "Jaffarabad\/Nasirabad",
"929224", "Kohat",
"929434", "Chitral",
"928295", "Barkhan\/Kohlu",
"928553", "Panjgur",
"922382", "Umerkot",
"929378", "Mardan",
"92222", "Hyderabad",
"927238", "Ghotki",
"929963", "Shangla",
"92423", "Lahore",
"92442", "Okara",
"92415", "Faisalabad",
"928256", "Chagai",
"928538", "Lasbela",
"924577", "Pakpattan",
"92689", "Rahim\ Yar\ Khan",
"92668", "Muzaffargarh",
"92219", "Karachi",
"925437", "Chakwal",
"92429", "Lahore",
"92225", "Hyderabad",
"92213", "Karachi",
"92683", "Rahim\ Yar\ Khan",
"92664", "Muzaffargarh",
"928523", "Kech",
"929979", "Mansehra\/Batagram",
"928235", "Killa\ Saifullah",
"928226", "Zhob",
"928436", "Mastung",
"92412", "Faisalabad",
"92445", "Okara",
"927223", "Jacobabad",
"922422", "Naushero\ Feroze",
"922386", "Umerkot",
"929463", "Swat",
"92619", "Multan",
"924538", "Bhakkar",
"926085", "Lodhran",
"92815", "Quetta",
"92485", "Sargodha",
"92622", "Bahawalpur",
"92643", "Dera\ Ghazi\ Khan",
"92492", "Kasur",
"928252", "Chagai",
"92649", "Dera\ Ghazi\ Khan",
"92482", "Sargodha",
"929397", "Buner",
"92812", "Quetta",
"92613", "Multan",
"92625", "Bahawalpur",
"925478", "Hafizabad",
"922426", "Naushero\ Feroze",
"929669", "D\.I\.\ Khan",
"922435", "Khairpur",
"928432", "Mastung",
"928222", "Zhob",
"926045", "Rajanpur",
"924598", "Mianwali",
"92495", "Kasur",
"929379", "Mardan",
"928332", "Sibi\/Ziarat",
"927239", "Ghotki",
"928242", "Loralai",
"925434", "Chakwal",
"92409", "Sahiwal",
"922335", "Mirpur\ Khas",
"922446", "Nawabshah",
"922326", "Tharparkar",
"924543", "Khushab",
"92463", "Toba\ Tek\ Singh",
"92484", "Sargodha",
"92498", "Kasur",
"92814", "Quetta",
"92639", "Bahawalnagar",
"928539", "Lasbela",
"92628", "Bahawalpur",
"92488", "Sargodha",
"92494", "Kasur",
"92818", "Quetta",
"92556", "Gujranwala",
"929227", "Kohat",
"929437", "Chitral",
"92469", "Toba\ Tek\ Singh",
"929654", "South\ Waziristan",
"92633", "Bahawalnagar",
"922356", "Sanghar",
"92624", "Bahawalpur",
"928282", "Musakhel",
"922982", "Thatta",
"929978", "Mansehra\/Batagram",
"92403", "Sahiwal",
"924574", "Pakpattan",
"92462", "Toba\ Tek\ Singh",
"929387", "Swabi",
"92405", "Sahiwal",
"928529", "Kech",
"92648", "Dera\ Ghazi\ Khan",
"928322", "Bolan",
"929634", "Tank",
"928442", "Kalat",
"929457", "Lower\ Dir",
"927229", "Jacobabad",
"929973", "Mansehra\/Batagram",
"925424", "Narowal",
"92614", "Multan",
"922325", "Tharparkar",
"922445", "Nawabshah",
"92635", "Bahawalnagar",
"922336", "Mirpur\ Khas",
"924548", "Khushab",
"928482", "Khuzdar",
"92465", "Toba\ Tek\ Singh",
"929694", "Lakki\ Marwat",
"92618", "Multan",
"929969", "Shangla",
"928559", "Panjgur",
"92402", "Sahiwal",
"929427", "Bajaur\ Agency",
"928352", "Dera\ Bugti",
"92632", "Bahawalnagar",
"922355", "Sanghar",
"92644", "Dera\ Ghazi\ Khan",
"92634", "Bahawalnagar",
"92642", "Dera\ Ghazi\ Khan",
"92615", "Multan",
"92623", "Bahawalpur",
"92493", "Kasur",
"92468", "Toba\ Tek\ Singh",
"929447", "Upper\ Dir",
"92819", "Quetta",
"929327", "Malakand",
"92489", "Sargodha",
"922385", "Umerkot",
"924593", "Mianwali",
"92404", "Sahiwal",
"928382", "Jaffarabad\/Nasirabad",
"929924", "Abottabad",
"925473", "Hafizabad",
"928292", "Barkhan\/Kohlu",
"926086", "Lodhran",
"922436", "Khairpur",
"927264", "Shikarpur",
"92645", "Dera\ Ghazi\ Khan",
"92612", "Multan",
"924533", "Bhakkar",
"922425", "Naushero\ Feroze",
"92408", "Sahiwal",
"925469", "Mandi\ Bahauddin",
"928232", "Killa\ Saifullah",
"929468", "Swat",
"925444", "Jhelum",
"926046", "Rajanpur",
"92629", "Bahawalpur",
"92638", "Bahawalnagar",
"92813", "Quetta",
"928564", "Awaran",
"92464", "Toba\ Tek\ Singh",
"92483", "Sargodha",
"92576", "Attock",
"92499", "Kasur",
"929954", "Haripur",
"92675", "Vehari",
"928377", "Jhal\ Magsi",
"928259", "Chagai",
"92567", "Sheikhupura",
"92927", "Karak",
"922328", "Tharparkar",
"922448", "Nawabshah",
"928229", "Zhob",
"928439", "Mastung",
"929976", "Mansehra\/Batagram",
"92672", "Vehari",
"929662", "D\.I\.\ Khan",
"922333", "Mirpur\ Khas",
"924545", "Khushab",
"922358", "Sanghar",
"92516", "Islamabad\/Rawalpindi",
"928532", "Lasbela",
"92713", "Sukkur",
"928264", "K\.Abdullah\/Pishin",
"924536", "Bhakkar",
"922433", "Khairpur",
"928249", "Loralai",
"926043", "Rajanpur",
"927232", "Ghotki",
"929372", "Mardan",
"92659", "Khanewal",
"928339", "Sibi\/Ziarat",
"92749", "Larkana",
"92674", "Vehari",
"922388", "Umerkot",
"929465", "Swat",
"922989", "Thatta",
"92536", "Gujrat",
"924596", "Mianwali",
"928289", "Musakhel",
"926083", "Lodhran",
"92678", "Vehari",
"92743", "Larkana",
"92653", "Khanewal",
"925476", "Hafizabad",
"922428", "Naushero\ Feroze",
"92719", "Sukkur",
"928477", "Kharan",
"926088", "Lodhran",
"924535", "Bhakkar",
"922423", "Naushero\ Feroze",
"928449", "Kalat",
"927222", "Jacobabad",
"928329", "Bolan",
"926067", "Layyah",
"928522", "Kech",
"92655", "Khanewal",
"92745", "Larkana",
"92712", "Sukkur",
"922977", "Badin",
"928359", "Dera\ Bugti",
"924595", "Mianwali",
"926048", "Rajanpur",
"929962", "Shangla",
"929466", "Swat",
"922383", "Umerkot",
"928552", "Panjgur",
"928489", "Khuzdar",
"925475", "Hafizabad",
"92742", "Larkana",
"92715", "Sukkur",
"92652", "Khanewal",
"922438", "Khairpur",
"928389", "Jaffarabad\/Nasirabad",
"92679", "Vehari",
"92744", "Larkana",
"92654", "Khanewal",
"922338", "Mirpur\ Khas",
"928299", "Barkhan\/Kohlu",
"92526", "Sialkot",
"92718", "Sukkur",
"922353", "Sanghar",
"92714", "Sukkur",
"92917", "Peshawar\/Charsadda",
"928239", "Killa\ Saifullah",
"929975", "Mansehra\/Batagram",
"92658", "Khanewal",
"92748", "Larkana",
"92673", "Vehari",
"925462", "Mandi\ Bahauddin",
"924546", "Khushab",
"922323", "Tharparkar",
"922443", "Nawabshah",
"92487", "Sargodha",
"92817", "Quetta",
"929653", "South\ Waziristan",
"929967", "Shangla",
"928557", "Panjgur",
"929429", "Bajaur\ Agency",
"929638", "Tank",
"925428", "Narowal",
"922972", "Badin",
"924573", "Pakpattan",
"929389", "Swabi",
"925433", "Chakwal",
"928527", "Kech",
"926062", "Layyah",
"924544", "Khushab",
"92866", "Gwadar",
"929698", "Lakki\ Marwat",
"929459", "Lower\ Dir",
"927227", "Jacobabad",
"92497", "Kasur",
"92627", "Bahawalpur",
"925467", "Mandi\ Bahauddin",
"92686", "Rahim\ Yar\ Khan",
"92216", "Karachi",
"929928", "Abottabad",
"928265", "K\.Abdullah\/Pishin",
"929464", "Swat",
"925448", "Jhelum",
"927268", "Shikarpur",
"929329", "Malakand",
"929449", "Upper\ Dir",
"928568", "Awaran",
"92426", "Lahore",
"929958", "Haripur",
"927263", "Shikarpur",
"92416", "Faisalabad",
"92407", "Sahiwal",
"924534", "Bhakkar",
"928266", "K\.Abdullah\/Pishin",
"929399", "Buner",
"925443", "Jhelum",
"929667", "D\.I\.\ Khan",
"92637", "Bahawalnagar",
"928563", "Awaran",
"929953", "Haripur",
"92446", "Okara",
"92467", "Toba\ Tek\ Singh",
"924594", "Mianwali",
"925474", "Hafizabad",
"929923", "Abottabad",
"92226", "Hyderabad",
"928372", "Jhal\ Magsi",
"929693", "Lakki\ Marwat",
"929229", "Kohat",
"928472", "Kharan",
"929439", "Chitral",
"925438", "Chakwal",
"92617", "Multan",
"927237", "Ghotki",
"92666", "Muzaffargarh",
"929377", "Mardan",
"92647", "Dera\ Ghazi\ Khan",
"929658", "South\ Waziristan",
"929633", "Tank",
"929974", "Mansehra\/Batagram",
"925423", "Narowal",
"924578", "Pakpattan",
"928537", "Lasbela",
"922979", "Badin",
"92677", "Vehari",
"926084", "Lodhran",
"929422", "Bajaur\ Agency",
"928357", "Dera\ Bugti",
"929926", "Abottabad",
"92256", "Dadu",
"92565", "Sheikhupura",
"928487", "Khuzdar",
"92913", "Peshawar\/Charsadda",
"92925", "Hangu\/Orakzai\ Agy",
"92919", "Peshawar\/Charsadda",
"929956", "Haripur",
"928327", "Bolan",
"929452", "Lower\ Dir",
"928447", "Kalat",
"928566", "Awaran",
"926069", "Layyah",
"928263", "K\.Abdullah\/Pishin",
"922434", "Khairpur",
"927266", "Shikarpur",
"926044", "Rajanpur",
"925446", "Jhelum",
"92562", "Sheikhupura",
"929382", "Swabi",
"92924", "Khyber\/Mohmand\ Agy",
"925435", "Chakwal",
"925426", "Narowal",
"92564", "Sheikhupura",
"929636", "Tank",
"92476", "Jhang",
"922334", "Mirpur\ Khas",
"928237", "Killa\ Saifullah",
"928387", "Jaffarabad\/Nasirabad",
"929655", "South\ Waziristan",
"928297", "Barkhan\/Kohlu",
"92928", "Bannu\/N\.\ Waziristan",
"929696", "Lakki\ Marwat",
"929442", "Upper\ Dir",
"92568", "Sheikhupura",
"929322", "Malakand",
"924575", "Pakpattan",
"928227", "Zhob",
"928437", "Mastung",
"92918", "Peshawar\/Charsadda",
"925425", "Narowal",
"92657", "Khanewal",
"929392", "Buner",
"92747", "Larkana",
"925436", "Chakwal",
"929635", "Tank",
"922324", "Tharparkar",
"922444", "Nawabshah",
"929695", "Lakki\ Marwat",
"928257", "Chagai",
"928379", "Jhal\ Magsi",
"924576", "Pakpattan",
"929656", "South\ Waziristan",
"92717", "Sukkur",
"92914", "Peshawar\/Charsadda",
"922354", "Sanghar",
"922987", "Thatta",
"928287", "Musakhel",
"92912", "Peshawar\/Charsadda",
"922384", "Umerkot",
"928268", "K\.Abdullah\/Pishin",
"92569", "Sheikhupura",
"929432", "Chitral",
"928479", "Kharan",
"929925", "Abottabad",
"929222", "Kohat",
"927265", "Shikarpur",
"922424", "Naushero\ Feroze",
"92915", "Peshawar\/Charsadda",
"925445", "Jhelum",
"92923", "Nowshera",
"92563", "Sheikhupura",
"928337", "Sibi\/Ziarat",
"928247", "Loralai",
"929955", "Haripur",
"928565", "Awaran",};
my $timezones = {
               '' => [
                       'Asia/Karachi'
                     ]
             };

    sub new {
      my $class = shift;
      my $number = shift;
      $number =~ s/(^\+92|\D)//g;
      my $self = bless({ country_code => '92', number => $number, formatters => $formatters, validators => $validators, timezones => $timezones, areanames => \%areanames}, $class);
      return $self if ($self->is_valid());
      $number =~ s/^(?:0)//;
      $self = bless({ country_code => '92', number => $number, formatters => $formatters, validators => $validators, areanames => \%areanames}, $class);
      return $self->is_valid() ? $self : undef;
    }
1;