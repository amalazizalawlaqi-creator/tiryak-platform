const path = require('path');
require('dotenv').config({ path: path.resolve(__dirname, '../../.env') });

const DEFAULT_RSA_PUBLIC_KEY = `-----BEGIN PUBLIC KEY-----
MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAs+ltdRngY+vbww3lxuwn
rrH7SMfABBa8YF4wpu/uB7LyAtt6+t/ToE0PN5DWnw/3dTuv8A+kbkkTQVS0K5dR
pSli4p/efO/lZOaLZhmVh8g3gm6VjD4BFo/ga++sQDcfIcIH5YI6EwpR99OFVShP
g0QsKvDwRPc57ZweZTHJnBTcq3LYV1y18581dbyjhDmpgbR+/2iWmfTnAg1OBInB
Lqn9OYnlomIqC8t/ienWdayK5H0VvYFTIS2dVT3oVu8gfSPgRlVDd+VJ/+lGA0Lx
qGcHK52nXgBT0s+z3V5W57MOyxQqy8NDDt+c5XKtwsgZlxd6rsOezCp14BOxWyCl
cwIDAQAB
-----END PUBLIC KEY-----`;

const DEFAULT_RSA_PRIVATE_KEY = `-----BEGIN PRIVATE KEY-----
MIIEvAIBADANBgkqhkiG9w0BAQEFAASCBKYwggSiAgEAAoIBAQCz6W11GeBj69vD
DeXG7CeusftIx8AEFrxgXjCm7+4HsvIC23r639OgTQ83kNafD/d1O6/wD6RuSRNB
VLQrl1GlKWLin9587+Vk5otmGZWHyDeCbpWMPgEWj+Br76xANx8hwgflgjoTClH3
04VVKE+DRCwq8PBE9zntnB5lMcmcFNyrcthXXLXznzV1vKOEOamBtH7/aJaZ9OcC
DU4EicEuqf05ieWiYioLy3+J6dZ1rIrkfRW9gVMhLZ1VPehW7yB9I+BGVUN35Un/
6UYDQvGoZwcrnadeAFPSz7PdXlbnsw7LFCrLw0MO35zlcq3CyBmXF3quw57MKnXg
E7FbIKVzAgMBAAECggEAAbbDPIQEQjoYptwMCKrD71hyDLhybizf8Im/1udJkjiJ
263G7HrouN84ZOQerKHp+UDvT88mVt1Kr1Wk6GwRnWGD4qV5PiF0Qv4l7Sa96O7n
Bc694qR4ktlzXt6H+o32ivYekyN8ICWksEK17iDAg9SeGG6hK1cGQ0A4fehNLmJ0
Y/P8SYIf11bRXMosqyqJGjFCNHx+Zjx0Im9wxRJjz3LgG25nUSuzYCSMXQJFth2J
EUvxtMwVLde9fma/uoXauqG2S71zbHCuYA6OEbwk4XGxDR70q8W6aiStxBXBCN4I
5dlUKvq0aQoM1HJB1oR0FytT8wM1fB0fMUvXkLpdsQKBgQDpSTtVHnytHLzUsazc
PBR8mM5u2oW3hkbtBkV7sac5SeCPv+lj//hN6/wloJILfXQpB+FkEPSvB1zVBE2G
sK2qEs+tuUzUrMD9Dxq8shjxfeFIpX3G2tfrtMM1k9umyu61OLmNTBoL3W6gSDbd
C6TvqAs/850qwgm10AhLDwoNqQKBgQDFbdEtmGG8hOFFLlCDWWt0gSXdrWpeBp5h
OMbq2kS2+jzUisabOzankSXvWL/In7AJxccoJOndrF5hebTfa2GdlGHCJuabH0sO
cvQ1RvZbXP7phJ5A+4uPH6aRYeZHKVAh2rNzI3RvMyqDlhc0lWURNn79xO0eEqBr
bGzol5AzuwKBgBgWfrDgUAFT+U+A9RdcgMUIxi/+ElaL3+Dzh9Mo2dp5fV16dG/l
606ockW0WcAj+Q2Pib9aXNmByh0Yr6Sbs6LfBGCsxHklSVwX5ivbu+WbmNp2dBFH
YYouBQYQOVr0k0dVDxu+4uWcvKKCMmAKpsI0OM0mq3DRzkzeqSyO5fvZAoGAfpTZ
b/VqfLdpw7RdNMoJRkpjn8zHDQALXeRMTVmigvrQM6nCitadRTSf8OSjGhugf7OJ
7Gg2dcVFQhQJbtHnZWQ0hYnxgvW+ZsY3Y01bONrYKZq46IsfQKWXY1E0lt2bHgmd
0q2hwoY4tONvf2xlv3KEW2p+aTCiIB4Fed9rOm8CgYArkDK68zcCDfjj4LdlJLnd
FJcHRasLIAMvFX0Gfgjpm2gpXsT1tgPtqOggA77GRdnYLlq+1jrNkcoCqLROgxUs
onZPfmq/iYS6/S9c79enA/yWT5irSdJQNpt6xhn8joWOVe/o09KNS1qHYEHokP8e
GOffeunOd4tYgvCG70h9Zw==
-----END PRIVATE KEY-----`;

module.exports = {
  PORT: parseInt(process.env.PORT || '5050', 10),
  NODE_ENV: process.env.NODE_ENV || 'development',
  DATABASE_URL: process.env.DATABASE_URL || 'postgresql://postgres@127.0.0.1:5432/tiryak_db',
  JWT_SECRET: process.env.JWT_SECRET || 'tiryak_dev_jwt_secret_change_in_production_2026_9f4b2a1c8e',
  HMAC_RX_SECRET: process.env.HMAC_RX_SECRET || 'tiryak_dev_rx_hmac_secret_2026_7d1e9c3a5b',
  RX_RSA_PUBLIC_KEY: (process.env.RX_RSA_PUBLIC_KEY || DEFAULT_RSA_PUBLIC_KEY).replace(/\\n/g, '\n'),
  RX_RSA_PRIVATE_KEY: (process.env.RX_RSA_PRIVATE_KEY || DEFAULT_RSA_PRIVATE_KEY).replace(/\\n/g, '\n'),
  ALLOWED_ORIGINS: process.env.ALLOWED_ORIGINS || '*',
  GEMINI_API_KEY: (process.env.GEMINI_API_KEY || '').trim(),
  GEMINI_MODEL: process.env.GEMINI_MODEL || 'gemini-2.5-flash',
};
