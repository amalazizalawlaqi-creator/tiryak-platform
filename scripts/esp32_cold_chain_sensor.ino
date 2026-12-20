/*
 * Tiryak (ترياق) Cold-Chain IoT Sensor Firmware for ESP32 + DS18B20 / DHT22
 * Sends authenticated real-time telemetry to POST /api/iot/telemetry
 */
#include <WiFi.h>
#include <HTTPClient.h>
#include <OneWire.h>
#include <DallasTemperature.h>

const char* WIFI_SSID = "YOUR_PHARMACY_WIFI";
const char* WIFI_PASS = "YOUR_WIFI_PASSWORD";
const char* SERVER_URL = "http://192.168.1.100:5050/api/iot/telemetry";
const char* IOT_DEVICE_KEY = "IOT-KEY-SANAA-01"; // Matches pharmacies.iot_device_key

#define ONE_WIRE_BUS 4
#define BATTERY_ADC_PIN 34
OneWire oneWire(ONE_WIRE_BUS);
DallasTemperature sensors(&oneWire);

void setup() {
  Serial.begin(115200);
  sensors.begin();
  WiFi.begin(WIFI_SSID, WIFI_PASS);
  while (WiFi.status() != WL_CONNECTED) {
    delay(500);
    Serial.print(".");
  }
  Serial.println("\n[Tiryak IoT] Connected to Wi-Fi");
}

void loop() {
  if (WiFi.status() == WL_CONNECTED) {
    sensors.requestTemperatures();
    float tempC = sensors.getTempCByIndex(0);
    int rawBat = analogRead(BATTERY_ADC_PIN);
    int solarBatPct = constrain(map(rawBat, 1800, 2600, 0, 100), 0, 100);

    if (tempC != DEVICE_DISCONNECTED_C) {
      HTTPClient http;
      http.begin(SERVER_URL);
      http.addHeader("Content-Type", "application/json");
      http.addHeader("x-iot-device-key", IOT_DEVICE_KEY);

      String payload = "{\"unitName\":\"ثلاجة الأدوية البيولوجية #1\",\"temperatureC\":" +
                       String(tempC, 2) + ",\"solarBatteryPercent\":" + String(solarBatPct) +
                       ",\"excursionMinutes\":5}";
      int code = http.POST(payload);
      Serial.printf("[Tiryak IoT] Temp=%.2fC Bat=%d%% -> HTTP %d\n", tempC, solarBatPct, code);
      http.end();
    }
  }
  delay(30000); // Report every 30 seconds
}
