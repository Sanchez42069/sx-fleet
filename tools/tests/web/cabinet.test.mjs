// Nøglebrikkens kode i nøgleskabet (web/cabinet.js).
import assert from "node:assert/strict";
import { test } from "node:test";
import { keyCode } from "../../../resources/sx-fleet/web/cabinet.js";

test("nøglebrikken: forbogstaverne og alle tal, også med bindestreg (Bravo 11-01)", () => {
  assert.equal(keyCode("Mike Kilo 01"), "MK01");
  assert.equal(keyCode("Bravo 11 01"), "B1101");
  assert.equal(keyCode("Bravo 11-01"), "B1101");
  assert.equal(keyCode("Mike Kilo 09-05"), "MK0905");
  assert.equal(keyCode("11-07"), "1107");
});
