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
package Number::Phone::StubCountry::JE;
use base qw(Number::Phone::StubCountry);

use strict;
use warnings;
use utf8;
our $VERSION = 1.20261210201219;

my $formatters = [
                {
                  'format' => '$1 $2',
                  'leading_digits' => '8001111',
                  'national_rule' => '0$1',
                  'pattern' => '(\\d{3})(\\d{4})'
                },
                {
                  'format' => '$1 $2 $3',
                  'leading_digits' => '845464',
                  'national_rule' => '0$1',
                  'pattern' => '(\\d{3})(\\d{2})(\\d{2})'
                },
                {
                  'format' => '$1 $2',
                  'leading_digits' => '800',
                  'national_rule' => '0$1',
                  'pattern' => '(\\d{3})(\\d{6})'
                },
                {
                  'format' => '$1 $2',
                  'leading_digits' => '
            1(?:
              3873|
              5(?:
                242|
                39[4-6]
              )|
              (?:
                697|
                768
              )[347]|
              9467
            )
          ',
                  'national_rule' => '0$1',
                  'pattern' => '(\\d{5})(\\d{4,5})'
                },
                {
                  'format' => '$1 $2',
                  'leading_digits' => '
            1(?:
              [2-69][02-9]|
              [78]
            )
          ',
                  'national_rule' => '0$1',
                  'pattern' => '(\\d{4})(\\d{5,6})'
                },
                {
                  'format' => '$1 $2 $3',
                  'leading_digits' => '
            [25]|
            7(?:
              0|
              6(?:
                [03-9]|
                2[356]
              )
            )
          ',
                  'national_rule' => '0$1',
                  'pattern' => '(\\d{2})(\\d{4})(\\d{4})'
                },
                {
                  'format' => '$1 $2',
                  'leading_digits' => '7',
                  'national_rule' => '0$1',
                  'pattern' => '(\\d{4})(\\d{6})'
                },
                {
                  'format' => '$1 $2 $3',
                  'leading_digits' => '[1389]',
                  'national_rule' => '0$1',
                  'pattern' => '(\\d{3})(\\d{3})(\\d{4})'
                }
              ];

my $validators = {
                'fixed_line' => '1534[0-24-8]\\d{5}',
                'geographic' => '1534[0-24-8]\\d{5}',
                'mobile' => '
          7(?:
            (?:
              (?:
                50|
                82
              )9|
              937
            )\\d|
            7(?:
              00[378]|
              97\\d
            )
          )\\d{5}
        ',
                'pager' => '
          76(?:
            464|
            652
          )\\d{5}|
          76(?:
            0[0-28]|
            2[356]|
            34|
            4[01347]|
            5[49]|
            6[0-369]|
            77|
            8[14]|
            9[139]
          )\\d{6}
        ',
                'personal_number' => '701511\\d{4}',
                'specialrate' => '(
          (?:
            8(?:
              4(?:
                4(?:
                  4(?:
                    05|
                    42|
                    69
                  )|
                  703
                )|
                5(?:
                  041|
                  800
                )
              )|
              7(?:
                0002|
                1206
              )
            )|
            90(?:
              066[59]|
              1810|
              71(?:
                07|
                55
              )
            )
          )\\d{4}
        )|(
          (?:
            3(?:
              0(?:
                07(?:
                  35|
                  81
                )|
                8901
              )|
              3\\d{4}|
              4(?:
                4(?:
                  4(?:
                    05|
                    42|
                    69
                  )|
                  703
                )|
                5(?:
                  041|
                  800
                )
              )|
              7(?:
                0002|
                1206
              )
            )|
            55\\d{4}
          )\\d{4}
        )',
                'toll_free' => '
          80(?:
            07(?:
              35|
              81
            )|
            8901
          )\\d{4}
        ',
                'voip' => '56\\d{8}'
              };
my %areanames = ();
$areanames{en} = {"441362", "Dereham",
"4419750", "Alford\ \(Aberdeen\)\/Strathdon",
"441544", "Kington",
"441794", "Romsey",
"441603", "Norwich",
"441569", "Stonehaven",
"4419752", "Alford\ \(Aberdeen\)",
"441409", "Holsworthy",
"441584", "Ludlow",
"441573", "Kelso",
"441665", "Alnwick",
"441475", "Greenock",
"441276", "Camberley",
"4413873", "Langholm",
"441502", "Lowestoft",
"441375", "Grays\ Thurrock",
"441866", "Kilchrenan",
"441554", "Llanelli",
"4414234", "Boroughbridge",
"4419757", "Strathdon",
"441778", "Bourne",
"441808", "Tomatin",
"441470", "Isle\ of\ Skye\ \-\ Edinbane",
"441309", "Forres",
"4414238", "Harrogate",
"441908", "Milton\ Keynes",
"441524", "Lancaster",
"441672", "Marlborough",
"441462", "Hitchin",
"441769", "South\ Molton",
"441270", "Crewe",
"441744", "St\ Helens",
"4412295", "Barrow\-in\-Furness",
"441594", "Lydney",
"441903", "Worthing",
"441376", "Braintree",
"4419644", "Patrington",
"442866", "Enniskillen",
"441865", "Oxford",
"441262", "Bridlington",
"4417687", "Keswick",
"4419648", "Hornsea",
"441534", "Jersey",
"441784", "Staines",
"44116", "Leicester",
"441803", "Torquay",
"441773", "Ripley",
"4419756", "Strathdon",
"4415074", "Alford\ \(Lincs\)",
"441578", "Lauder",
"441754", "Skegness",
"441872", "Truro",
"441702", "Southend\-on\-Sea",
"4419759", "Alford\ \(Aberdeen\)",
"4414373", "Clynderwen\ \(Clunderwen\)",
"441666", "Malmesbury",
"44287", "Northern\ Ireland",
"441275", "Clevedon",
"441972", "Glenborrodale",
"441476", "Grantham",
"4415078", "Alford\ \(Lincs\)",
"4413395", "Aboyne",
"441209", "Redruth",
"441724", "Scunthorpe",
"441608", "Chipping\ Norton",
"441562", "Kidderminster",
"441697", "Brampton",
"441947", "Whitby",
"441887", "Aberfeldy",
"441776", "Stranraer",
"441806", "Shetland",
"441600", "Monmouth",
"441841", "Newquay\ \(Padstow\)",
"441631", "Oban",
"441424", "Hastings",
"441981", "Wormbridge",
"441234", "Bedford",
"441344", "Bracknell",
"441369", "Dunoon",
"442879", "Magherafelt",
"441570", "Lampeter",
"441384", "Dudley",
"441968", "Penicuik",
"4418905", "Ayton",
"441373", "Frome",
"441691", "Oswestry",
"441294", "Ardrossan",
"441987", "Ebbsfleet",
"441637", "Newquay",
"441454", "Chipping\ Sodbury",
"4418511", "Great\ Bernera\/Stornoway",
"441302", "Doncaster",
"441575", "Kirriemuir",
"442837", "Armagh",
"4418471", "Thurso\/Tongue",
"4419753", "Strathdon",
"4414379", "Haverfordwest",
"441354", "Chatteris",
"441827", "Tamworth",
"441144", "Sheffield",
"442891", "Bangor\ \(Co\.\ Down\)",
"4414376", "Haverfordwest",
"441663", "New\ Mills",
"441484", "Huddersfield",
"441509", "Loughborough",
"441957", "Mid\ Yell",
"441473", "Ipswich",
"441469", "Killingholme",
"441278", "Bridgwater",
"441821", "Kinrossie",
"441444", "Haywards\ Heath",
"441857", "Sanday",
"441324", "Falkirk",
"442897", "Saintfield",
"441951", "Colonsay",
"441931", "Shap",
"441900", "Workington",
"441284", "Bury\ St\ Edmunds",
"441681", "Isle\ of\ Mull\ \-\ Fionnphort",
"441394", "Felixstowe",
"441273", "Brighton",
"4414372", "Clynderwen\ \(Clunderwen\)",
"441911", "Tyneside\/Durham\/Sunderland",
"441576", "Lockerbie",
"442827", "Ballymoney",
"4416865", "Newtown",
"4414370", "Haverfordwest\/Clynderwen\ \(Clunderwen\)",
"4414304", "North\ Cave",
"441997", "Strathpeffer",
"441837", "Okehampton",
"441647", "Moretonhampstead",
"441606", "Northwich",
"441687", "Mallaig",
"441937", "Wetherby",
"4414308", "Market\ Weighton",
"441269", "Ammanford",
"4414341", "Bellingham\/Haltwhistle\/Hexham",
"4417683", "Appleby",
"441478", "Isle\ of\ Skye\ \-\ Portree",
"441917", "Sunderland",
"442821", "Martinstown",
"441770", "Isle\ of\ Arran",
"441244", "Chester",
"441641", "Strathy",
"441334", "St\ Andrews",
"441668", "Bamburgh",
"441224", "Aberdeen",
"44114708", "Sheffield",
"441621", "Maldon",
"441709", "Rotherham",
"441879", "Scarinish",
"4414377", "Haverfordwest",
"442868", "Kesh",
"441963", "Wincanton",
"442841", "Rostrevor",
"441805", "Torrington",
"442887", "Dungannon",
"441775", "Spalding",
"441651", "Oldmeldrum",
"441254", "Blackburn",
"442847", "Northern\ Ireland",
"441905", "Worcester",
"441202", "Bournemouth",
"4415395", "Grange\-over\-Sands",
"441494", "High\ Wycombe",
"441863", "Ardgay",
"442881", "Newtownstewart",
"441748", "Richmond",
"441598", "Lynton",
"4413393", "Aboyne",
"441761", "Temple\ Cloud",
"44281", "Northern\ Ireland",
"4418474", "Thurso",
"441912", "Tyneside",
"441320", "Fort\ Augustus",
"441440", "Haverhill",
"441892", "Tunbridge\ Wells",
"441235", "Abingdon",
"441932", "Weybridge",
"441425", "Ringwood",
"441226", "Barnsley",
"441436", "Helensburgh",
"442310", "Portsmouth",
"44283", "Northern\ Ireland",
"4418478", "Thurso",
"441496", "Port\ Ellen",
"441992", "Lea\ Valley",
"441295", "Banbury",
"441767", "Sandy",
"441832", "Clopton",
"441642", "Middlesbrough",
"4416860", "Newtown\/Llanidloes",
"441140", "Sheffield",
"4414375", "Clynderwen\ \(Clunderwen\)",
"441350", "Dunkeld",
"442822", "Northern\ Ireland",
"441553", "Kings\ Lynn",
"441256", "Basingstoke",
"441538", "Ipstones",
"441788", "Rugby",
"441455", "Hinckley",
"4416862", "Llanidloes",
"44291", "Cardiff",
"4416974", "Raughton\ Head",
"441480", "Huntingdon",
"441290", "Cumnock",
"441733", "Peterborough",
"441583", "Carradale",
"441380", "Devizes",
"4418909", "Ayton",
"441355", "East\ Kilbride",
"441145", "Sheffield",
"441450", "Hawick",
"441207", "Consett",
"442842", "Kircubbin",
"4418518", "Stornoway",
"441758", "Pwllheli",
"4418906", "Ayton",
"441485", "Hunstanton",
"441622", "Maidstone",
"441286", "Caernarfon",
"442882", "Omagh",
"441445", "Gairloch",
"441246", "Chesterfield",
"441325", "Darlington",
"4418514", "Great\ Bernera",
"44161", "Manchester",
"441543", "Cannock",
"441793", "Swindon",
"441340", "Craigellachie\ \(Aberlour\)",
"441420", "Alton",
"441604", "Northampton",
"441728", "Saxmundham",
"441652", "Brigg",
"4412293", "Millom",
"4416867", "Llanidloes",
"441250", "Blairgowrie",
"4418902", "Coldstream",
"441407", "Holyhead",
"4415396", "Sedbergh",
"441395", "Budleigh\ Salterton",
"441842", "Thetford",
"441285", "Cirencester",
"441982", "Builth\ Wells",
"441490", "Corwen",
"441723", "Scarborough",
"441146", "Sheffield",
"441356", "Brechin",
"441548", "Kingsbridge",
"441798", "Pulborough",
"4418900", "Coldstream\/Ayton",
"441561", "Laurencekirk",
"441588", "Bishops\ Castle",
"441738", "Perth",
"441753", "Slough",
"441692", "North\ Walsham",
"441567", "Killin",
"441882", "Kinloch\ Rannoch",
"441326", "Falmouth",
"441942", "Wigan",
"441245", "Chelmsford",
"441446", "Barry",
"441335", "Ashbourne",
"441558", "Llandeilo",
"441435", "Heathfield",
"441346", "Fraserburgh",
"441922", "Walsall",
"441225", "Bath",
"441236", "Coatbridge",
"4418907", "Ayton",
"442892", "Lisburn",
"441852", "Kilmelford",
"4414348", "Hexham",
"4419467", "Gosforth",
"4414301", "North\ Cave\/Market\ Weighton",
"441301", "Arrochar",
"441330", "Banchory",
"441456", "Glenurquhart",
"441255", "Clacton\-on\-Sea",
"441952", "Telford",
"441528", "Laggan",
"441743", "Shrewsbury",
"4416866", "Newtown",
"441593", "Lybster",
"441280", "Buckingham",
"441904", "York",
"4416869", "Newtown",
"441296", "Aylesbury",
"441495", "Pontypool",
"441822", "Tavistock",
"441386", "Evesham",
"441307", "Forfar",
"44292", "Cardiff",
"4414344", "Bellingham",
"441288", "Bude",
"441756", "Skipton",
"4414231", "Harrogate\/Boroughbridge",
"441398", "Dulverton",
"441899", "Biggar",
"441443", "Pontypridd",
"441323", "Eastbourne",
"441520", "Lochcarron",
"441689", "Orpington",
"441939", "Wem",
"441795", "Sittingbourne",
"441267", "Carmarthen",
"441545", "Llanarth",
"441919", "Durham",
"44114704", "Sheffield",
"4413397", "Ballater",
"441726", "St\ Austell",
"441550", "Llandovery",
"4412292", "Barrow\-in\-Furness",
"441353", "Ely",
"441143", "Sheffield",
"442829", "Kilrea",
"441248", "Bangor\ \(Gwynedd\)",
"4412290", "Barrow\-in\-Furness\/Millom",
"441664", "Melton\ Mowbray",
"441261", "Banff",
"441483", "Guildford",
"441474", "Gravesend",
"441383", "Dunfermline",
"441871", "Castlebay",
"441730", "Petersfield",
"441580", "Cranbrook",
"441293", "Crawley",
"441629", "Matlock",
"441228", "Carlisle",
"442849", "Northern\ Ireland",
"441555", "Lanark",
"441438", "Stevenage",
"4413390", "Aboyne\/Ballater",
"441977", "Pontefract",
"441453", "Dursley",
"4413392", "Aboyne",
"441746", "Bridgnorth",
"441707", "Welwyn\ Garden\ City",
"441659", "Sanquhar",
"441877", "Callander",
"4416863", "Llanidloes",
"4412297", "Millom",
"441786", "Stirling",
"441536", "Kettering",
"441525", "Leighton\ Buzzard",
"441258", "Blandford",
"441233", "Ashford\ \(Kent\)",
"441343", "Elgin",
"441790", "Spilsby",
"441540", "Kingussie",
"441971", "Scourie",
"442889", "Fivemiletown",
"441253", "Blackpool",
"441595", "Lerwick\,\ Foula\ \&\ Fair\ Isle",
"4413396", "Ballater",
"4415071", "Louth\/Alford\ \(Lincs\)\/Spilsby\ \(Horncastle\)",
"441745", "Rhyl",
"4413399", "Ballater",
"441720", "Isles\ of\ Scilly",
"441493", "Great\ Yarmouth",
"441989", "Ross\-on\-Wye",
"441639", "Neath",
"441428", "Haslemere",
"441556", "Castle\ Douglas",
"442871", "Londonderry",
"441348", "Fishguard",
"441864", "Abington\ \(Crawford\)",
"441361", "Duns",
"441433", "Hathersage",
"441223", "Cambridge",
"441949", "Whatton",
"441889", "Rugeley",
"441388", "Bishop\ Auckland",
"441298", "Buxton",
"441750", "Selkirk",
"441367", "Faringdon",
"441526", "Martin",
"4419755", "Alford\ \(Aberdeen\)",
"442877", "Limavady",
"441535", "Keighley",
"441785", "Stafford",
"441458", "Glastonbury",
"441467", "Inverurie",
"441796", "Pitlochry",
"441358", "Ellon",
"441546", "Lochgilphead",
"441677", "Bedale",
"441859", "Harris",
"441488", "Hungerford",
"4418903", "Coldstream",
"442899", "Northern\ Ireland",
"441243", "Chichester",
"4413881", "Bishop\ Auckland\/Stanhope\ \(Eastgate\)",
"441333", "Peat\ Inn\ \(Leven\ \(Fife\)\)",
"441780", "Stamford",
"441501", "Harthill",
"441530", "Coalville",
"4419641", "Hornsea\/Patrington",
"441929", "Wareham",
"441328", "Fakenham",
"441461", "Gretna",
"4412299", "Millom",
"441283", "Burton\-on\-Trent",
"441590", "Lymington",
"441740", "Sedgefield",
"441274", "Bradford",
"441671", "Newton\ Stewart",
"441829", "Tarporley",
"4412296", "Barrow\-in\-Furness",
"441736", "Penzance",
"441586", "Campbeltown",
"441725", "Rockbourne",
"441959", "Westerham",
"441653", "Malton",
"441792", "Swansea",
"441967", "Strontian",
"441542", "Keith",
"4415070", "Louth\/Alford\ \(Lincs\)\/Spilsby\ \(Horncastle\)",
"4419647", "Patrington",
"4415072", "Spilsby\ \(Horncastle\)",
"441429", "Hartlepool",
"441239", "Cardigan",
"441349", "Dingwall",
"441988", "Wigtown",
"441638", "Newmarket",
"441848", "Thornhill",
"441364", "Ashburton",
"442883", "Northern\ Ireland",
"4414303", "North\ Cave",
"441299", "Bewdley",
"441623", "Mansfield",
"441389", "Dumbarton",
"441948", "Whitchurch",
"441888", "Turriff",
"441698", "Motherwell",
"442843", "Newcastle\ \(Co\.\ Down\)",
"4417684", "Pooley\ Bridge",
"441582", "Luton",
"441732", "Sevenoaks",
"4413882", "Stanhope\ \(Eastgate\)",
"4419642", "Hornsea",
"441858", "Market\ Harborough",
"4414236", "Harrogate",
"441359", "Pakenham",
"441277", "Brentwood",
"441928", "Runcorn",
"442823", "Northern\ Ireland",
"4419640", "Hornsea\/Patrington",
"4415077", "Louth",
"44151", "Liverpool",
"442898", "Belfast",
"441643", "Minehead",
"441833", "Barnard\ Castle",
"441489", "Bishops\ Waltham",
"441993", "Witney",
"4414239", "Boroughbridge",
"4413880", "Bishop\ Auckland\/Stanhope\ \(Eastgate\)",
"441828", "Coupar\ Angus",
"441464", "Insch",
"441933", "Wellingborough",
"441683", "Moffat",
"44114701", "Sheffield",
"441449", "Stowmarket",
"442838", "Portadown",
"441674", "Montrose",
"441329", "Fareham",
"441271", "Barnstaple",
"441913", "Durham",
"441522", "Lincoln",
"4419649", "Hornsea",
"441688", "Isle\ of\ Mull\ \-\ Tobermory",
"441938", "Welshpool",
"4414230", "Harrogate\/Boroughbridge",
"441823", "Taunton",
"441289", "Berwick\-upon\-Tweed",
"441667", "Nairn",
"441592", "Kirkcaldy",
"4414232", "Harrogate",
"441477", "Holmes\ Chapel",
"441918", "Tyneside",
"4419646", "Patrington",
"441953", "Wymondham",
"441782", "Stoke\-on\-Trent",
"441838", "Dalmally",
"442893", "Ballyclare",
"4412291", "Barrow\-in\-Furness\/Millom",
"441264", "Andover",
"441661", "Prudhoe",
"441923", "Watford",
"442828", "Larne",
"441249", "Chippenham",
"441471", "Isle\ of\ Skye\ \-\ Broadford",
"441883", "Caterham",
"441943", "Guiseley",
"441371", "Great\ Dunmow",
"442848", "Northern\ Ireland",
"441439", "Helmsley",
"441704", "Southport",
"441874", "Brecon",
"441752", "Plymouth",
"441628", "Maidenhead",
"4413391", "Aboyne\/Ballater",
"4419754", "Alford\ \(Aberdeen\)",
"4415076", "Louth",
"4414237", "Harrogate",
"4415079", "Alford\ \(Lincs\)",
"441377", "Driffield",
"441259", "Alloa",
"442867", "Lisnaskea",
"4419758", "Strathdon",
"441722", "Salisbury",
"441843", "Thanet",
"441633", "Newport",
"441983", "Isle\ of\ Wight",
"441499", "Inveraray",
"442888", "Northern\ Ireland",
"441974", "Llanon",
"4418515", "Stornoway",
"441650", "Cemmaes\ Road",
"442896", "Belfast",
"4414307", "Market\ Weighton",
"44238", "Southampton",
"441895", "Uxbridge",
"441926", "Warwick",
"441342", "East\ Grinstead",
"441935", "Yeovil",
"441685", "Merthyr\ Tydfil",
"441422", "Halifax",
"441799", "Saffron\ Walden",
"4419643", "Patrington",
"441915", "Sunderland",
"441549", "Lairg",
"4418901", "Coldstream\/Ayton",
"442880", "Carrickmore",
"441856", "Orkney",
"44113", "Leeds",
"441564", "Lapworth",
"44141", "Glasgow",
"441404", "Honiton",
"441620", "North\ Berwick",
"441452", "Gloucester",
"442840", "Banbridge",
"442825", "Ballymena",
"441292", "Ayr",
"441995", "Garstang",
"441382", "Dundee",
"441835", "St\ Boswells",
"4415073", "Louth",
"441986", "Bungay",
"441636", "Newark\-on\-Trent",
"441625", "Macclesfield",
"441482", "Kingston\-upon\-Hull",
"441559", "Llandysul",
"442845", "Northern\ Ireland",
"4414302", "North\ Cave",
"441142", "Sheffield",
"44114702", "Sheffield",
"442820", "Ballycastle",
"441352", "Mold",
"4414300", "North\ Cave\/Market\ Weighton",
"44131", "Edinburgh",
"4414374", "Clynderwen\ \(Clunderwen\)",
"441830", "Kirkwhelpington",
"441771", "Maud",
"441304", "Dover",
"441655", "Maybole",
"441680", "Isle\ of\ Mull\ \-\ Craignure",
"441529", "Sleaford",
"4414378", "Haverfordwest",
"441946", "Whitehaven",
"441322", "Dartford",
"441910", "Tyneside\/Durham\/Sunderland",
"441886", "Bromyard\ \(Knightwick\/Leigh\ Sinton\)",
"441442", "Hemel\ Hempstead",
"441777", "Retford",
"442885", "Ballygawley",
"441807", "Ballindalloch",
"4418475", "Thurso",
"442830", "Newry",
"441764", "Crieff",
"44118", "Reading",
"441599", "Kyle",
"4414309", "Market\ Weighton",
"441749", "Shepton\ Mallet",
"4414345", "Haltwhistle",
"4414306", "Market\ Weighton",
"441392", "Exeter",
"441626", "Newton\ Abbot",
"441845", "Thirsk",
"441635", "Newbury",
"441282", "Burnley",
"441985", "Warminster",
"442846", "Northern\ Ireland",
"441950", "Sandwick",
"441695", "Skelmersdale",
"441332", "Derby",
"441885", "Pencombe",
"441945", "Wisbech",
"441242", "Cheltenham",
"44239", "Portsmouth",
"442886", "Cookstown",
"4416861", "Newtown\/Llanidloes",
"441656", "Bridgend",
"442890", "Belfast",
"441920", "Ware",
"441789", "Stratford\-upon\-Avon",
"441539", "Kendal",
"441690", "Betws\-y\-Coed",
"441571", "Lochinver",
"441916", "Tyneside",
"441880", "Tarbert",
"441855", "Ballachulish",
"4414233", "Boroughbridge",
"441759", "Pocklington",
"442895", "Belfast",
"441896", "Galashiels",
"441432", "Hereford",
"441925", "Warrington",
"441577", "Kinross",
"442826", "Northern\ Ireland",
"441492", "Colwyn\ Bay",
"44115", "Nottingham",
"441646", "Milford\ Haven",
"441825", "Uckfield",
"44121", "Birmingham",
"441204", "Bolton",
"441980", "Amesbury",
"441840", "Camelford",
"441630", "Market\ Drayton",
"441729", "Settle",
"441252", "Aldershot",
"441955", "Wick",
"44241", "Coventry",
"4418476", "Tongue",
"441463", "Inverness",
"441684", "Malvern",
"441934", "Weston\-super\-Mare",
"441673", "Market\ Rasen",
"441914", "Tyneside",
"4414371", "Haverfordwest\/Clynderwen\ \(Clunderwen\)",
"441565", "Knutsford",
"4418479", "Tongue",
"441337", "Ladybank",
"441405", "Goole",
"441206", "Colchester",
"4414342", "Bellingham",
"441397", "Fort\ William",
"441287", "Guisborough",
"441669", "Rothbury",
"442824", "Northern\ Ireland",
"4414340", "Bellingham\/Haltwhistle\/Hexham",
"441479", "Grantown\-on\-Spey",
"441300", "Cerne\ Abbas",
"441644", "New\ Galloway",
"441834", "Narberth",
"441241", "Arbroath",
"441994", "St\ Clears",
"441268", "Basildon",
"441503", "Looe",
"441257", "Coppull",
"441624", "Isle\ of\ Man",
"441400", "Honington",
"441431", "Helmsdale",
"441379", "Diss",
"442844", "Downpatrick",
"441708", "Romford",
"441878", "Lochboisdale",
"441497", "Hay\-on\-Wye",
"441766", "Porthmadog",
"4418904", "Coldstream",
"441572", "Oakham",
"441305", "Dorchester",
"44114703", "Sheffield",
"4414347", "Hexham",
"4418519", "Great\ Bernera",
"441654", "Machynlleth",
"441227", "Canterbury",
"441491", "Henley\-on\-Thames",
"4418516", "Great\ Bernera",
"441560", "Moscow",
"441363", "Crediton",
"442884", "Northern\ Ireland",
"441978", "Wrexham",
"4418908", "Coldstream",
"4415394", "Hawkshead",
"441765", "Ripon",
"441297", "Axminster",
"441387", "Dumfries",
"441306", "Dorking",
"441341", "Barmouth",
"441457", "Glossop",
"441200", "Clitheroe",
"441984", "Watchet\ \(Williton\)",
"441634", "Medway",
"441844", "Thame",
"4418477", "Tongue",
"441368", "Dunbar",
"441869", "Bicester",
"441381", "Fortrose",
"441944", "West\ Heslerton",
"441884", "Tiverton",
"441291", "Chepstow",
"441694", "Church\ Stretton",
"441873", "Abergavenny",
"4418512", "Stornoway",
"441969", "Leyburn",
"441451", "Stow\-on\-the\-Wold",
"441347", "Easingwold",
"441427", "Gainsborough",
"441237", "Bideford",
"4418510", "Great\ Bernera\/Stornoway",
"441772", "Preston",
"4418470", "Thurso\/Tongue",
"4416868", "Newtown",
"441566", "Launceston",
"441141", "Sheffield",
"441854", "Ullapool",
"441327", "Daventry",
"442894", "Antrim",
"441263", "Cromer",
"441508", "Brooke",
"441924", "Wakefield",
"441481", "Guernsey",
"4418472", "Thurso",
"4416864", "Llanidloes",
"441760", "Swaffham",
"441678", "Bala",
"441279", "Bishops\ Stortford",
"4414305", "North\ Cave",
"441357", "Strathaven",
"441824", "Ruthin",
"4414349", "Bellingham",
"4418517", "Stornoway",
"441205", "Boston",
"441902", "Wolverhampton",
"441406", "Holbeach",
"4414346", "Hexham",
"44280", "Northern\ Ireland",
"441954", "Madingley",
"442311", "Southampton",
"441487", "Warboys",
"441460", "Chard",
"44114705", "Sheffield",
"441670", "Morpeth",
"441768", "Penrith",
"441591", "Llanwrtyd\ Wells",
"441706", "Rochdale",
"441876", "Lochmaddy",
"44247", "Coventry",
"441787", "Sudbury",
"441472", "Grimsby",
"441597", "Llandrindod\ Wells",
"441747", "Shaftesbury",
"4420", "London",
"441531", "Ledbury",
"441303", "Folkestone",
"4414235", "Harrogate",
"441579", "Liskeard",
"441403", "Horsham",
"441727", "St\ Albans",
"441751", "Pickering",
"441372", "Esher",
"441505", "Johnstone",
"441465", "Girvan",
"441675", "Coleshill",
"441721", "Peebles",
"44114709", "Sheffield",
"441609", "Northallerton",
"441757", "Selby",
"4414343", "Haltwhistle",
"441360", "Killearn",
"441563", "Kilmarnock",
"441208", "Bodmin",
"442870", "Coleraine",
"4413394", "Ballater",
"4419751", "Alford\ \(Aberdeen\)\/Strathdon",
"441862", "Tain",
"4415242", "Hornby",
"441737", "Redhill",
"44114707", "Sheffield",
"441506", "Bathgate",
"4418473", "Thurso",
"441970", "Aberystwyth",
"441568", "Leominster",
"441581", "New\ Luce",
"441700", "Rothesay",
"441870", "Isle\ of\ Benbecula",
"4413398", "Aboyne",
"441408", "Golspie",
"441466", "Huntly",
"441797", "Rye",
"441962", "Winchester",
"441547", "Knighton",
"4415075", "Spilsby\ \(Horncastle\)",
"44286", "Northern\ Ireland",
"441676", "Meriden",
"4416973", "Wigton",
"441875", "Tranent",
"441366", "Downham\ Market",
"441527", "Redditch",
"44114700", "Sheffield",
"441260", "Congleton",
"4412298", "Barrow\-in\-Furness",
"441308", "Bridport",
"441779", "Peterhead",
"441809", "Tomdoun",
"44117", "Bristol",
"4419645", "Hornsea",
"441763", "Royston",
"4413885", "Stanhope\ \(Eastgate\)",
"441909", "Worksop",
"441557", "Kirkcudbright",
"4418513", "Stornoway",
"4412294", "Barrow\-in\-Furness",};
my $timezones = {
               '' => [
                       'Europe/Guernsey',
                       'Europe/Isle_of_Man',
                       'Europe/Jersey',
                       'Europe/London'
                     ],
               '1' => [
                        'Europe/London'
                      ],
               '1481' => [
                           'Europe/Guernsey'
                         ],
               '1534' => [
                           'Europe/Jersey'
                         ],
               '1624' => [
                           'Europe/Isle_of_Man'
                         ],
               '2' => [
                        'Europe/London'
                      ],
               '3' => [
                        'Europe/Guernsey',
                        'Europe/Isle_of_Man',
                        'Europe/London'
                      ],
               '5' => [
                        'Europe/Guernsey',
                        'Europe/Isle_of_Man',
                        'Europe/London'
                      ],
               '70' => [
                         'Europe/Guernsey',
                         'Europe/Isle_of_Man',
                         'Europe/London'
                       ],
               '71' => [
                         'Europe/Guernsey',
                         'Europe/Isle_of_Man',
                         'Europe/London'
                       ],
               '72' => [
                         'Europe/Guernsey',
                         'Europe/Isle_of_Man',
                         'Europe/London'
                       ],
               '73' => [
                         'Europe/Guernsey',
                         'Europe/Isle_of_Man',
                         'Europe/London'
                       ],
               '74' => [
                         'Europe/Guernsey',
                         'Europe/Isle_of_Man',
                         'Europe/London'
                       ],
               '75' => [
                         'Europe/Guernsey',
                         'Europe/Isle_of_Man',
                         'Europe/London'
                       ],
               '760' => [
                          'Europe/Guernsey',
                          'Europe/Isle_of_Man',
                          'Europe/London'
                        ],
               '762' => [
                          'Europe/Guernsey',
                          'Europe/Isle_of_Man',
                          'Europe/London'
                        ],
               '763' => [
                          'Europe/Guernsey',
                          'Europe/Isle_of_Man',
                          'Europe/London'
                        ],
               '7640' => [
                           'Europe/Guernsey',
                           'Europe/Isle_of_Man',
                           'Europe/London'
                         ],
               '7641' => [
                           'Europe/Guernsey',
                           'Europe/Isle_of_Man',
                           'Europe/London'
                         ],
               '7643' => [
                           'Europe/Guernsey',
                           'Europe/Isle_of_Man',
                           'Europe/London'
                         ],
               '7644' => [
                           'Europe/Guernsey',
                           'Europe/Isle_of_Man',
                           'Europe/London'
                         ],
               '7646' => [
                           'Europe/Guernsey',
                           'Europe/Isle_of_Man',
                           'Europe/London'
                         ],
               '765' => [
                          'Europe/Guernsey',
                          'Europe/Isle_of_Man',
                          'Europe/London'
                        ],
               '766' => [
                          'Europe/Guernsey',
                          'Europe/Isle_of_Man',
                          'Europe/London'
                        ],
               '767' => [
                          'Europe/Guernsey',
                          'Europe/Isle_of_Man',
                          'Europe/London'
                        ],
               '768' => [
                          'Europe/Guernsey',
                          'Europe/Isle_of_Man',
                          'Europe/London'
                        ],
               '7693' => [
                           'Europe/Guernsey',
                           'Europe/Isle_of_Man',
                           'Europe/London'
                         ],
               '7699' => [
                           'Europe/Guernsey',
                           'Europe/Isle_of_Man',
                           'Europe/London'
                         ],
               '77' => [
                         'Europe/Guernsey',
                         'Europe/Isle_of_Man',
                         'Europe/London'
                       ],
               '78' => [
                         'Europe/Guernsey',
                         'Europe/Isle_of_Man',
                         'Europe/London'
                       ],
               '79' => [
                         'Europe/Guernsey',
                         'Europe/Isle_of_Man',
                         'Europe/London'
                       ],
               '8' => [
                        'Europe/Guernsey',
                        'Europe/Isle_of_Man',
                        'Europe/London'
                      ],
               '9' => [
                        'Europe/Guernsey',
                        'Europe/Isle_of_Man',
                        'Europe/London'
                      ]
             };

    sub new {
      my $class = shift;
      my $number = shift;
      $number =~ s/(^\+44|\D)//g;
      my $self = bless({ country_code => '44', number => $number, formatters => $formatters, validators => $validators, timezones => $timezones, areanames => \%areanames}, $class);
      return $self if ($self->is_valid());
      $number =~ s/^(?:([0-24-8]\d{5})$|0|180020)//;
      $self = bless({ country_code => '44', number => $number, formatters => $formatters, validators => $validators, areanames => \%areanames}, $class);
      return $self->is_valid() ? $self : undef;
    }
1;