import assert from "node:assert/strict";
import test from "node:test";

import type { StopOnRoute } from "../src/domain.ts";
import { SEGMENT_POSITION_POLICY_V1, shareTowardNextStop } from "../src/segmentPosition.ts";

// SYNTHETIC stops 1.11 km apart on one meridian (0.01° of latitude).
const current: StopOnRoute = { stopId: "SYN-1", name: "Synthetic 1", sequence: 1, latitude: 33.5, longitude: 126.5 };
const next: StopOnRoute = { stopId: "SYN-2", name: "Synthetic 2", sequence: 2, latitude: 33.51, longitude: 126.5 };
const at = (share: number, eastMeters = 0) => ({
  latitude: 33.5 + 0.01 * share,
  longitude: 126.5 + eastMeters / (111_195 * Math.cos((33.5 * Math.PI) / 180)),
});

test("the share is the part of the line covered, in tenths, rounded down", () => {
  assert.equal(shareTowardNextStop(current, next, at(0)), 0);
  assert.equal(shareTowardNextStop(current, next, at(0.04)), 0);
  assert.equal(shareTowardNextStop(current, next, at(0.3)), 0.3);
  assert.equal(shareTowardNextStop(current, next, at(0.39)), 0.3);
  assert.equal(shareTowardNextStop(current, next, at(0.55)), 0.5);
});

test("it never reaches the next stop: arrival is the provider's stop order to report", () => {
  assert.equal(shareTowardNextStop(current, next, at(0.97)), SEGMENT_POSITION_POLICY_V1.maxShare);
  assert.equal(shareTowardNextStop(current, next, at(1)), SEGMENT_POSITION_POLICY_V1.maxShare);
});

test("a point that is not on this segment gives nothing", () => {
  assert.equal(shareTowardNextStop(current, next, at(-0.05)), undefined, "behind the current stop");
  assert.equal(shareTowardNextStop(current, next, at(1.05)), undefined, "beyond the next stop");
  assert.equal(shareTowardNextStop(current, next, at(0.5, 140)), 0.5, "inside the offset bound");
  assert.equal(shareTowardNextStop(current, next, at(0.5, 160)), undefined, "off the line");
});

test("missing, zero or impossible coordinates give nothing", () => {
  assert.equal(shareTowardNextStop(current, undefined, at(0.5)), undefined, "the last stop has no next");
  assert.equal(shareTowardNextStop(current, { ...next, latitude: undefined }, at(0.5)), undefined);
  assert.equal(shareTowardNextStop({ ...current, longitude: undefined }, next, at(0.5)), undefined);
  assert.equal(shareTowardNextStop(current, next, {}), undefined);
  assert.equal(shareTowardNextStop(current, next, { latitude: 0, longitude: 0 }), undefined, "TAGO's empty coordinate");
  assert.equal(shareTowardNextStop(current, next, { latitude: Number.NaN, longitude: 126.5 }), undefined);
});

test("stops too close together leave nothing to show between them", () => {
  const close: StopOnRoute = { ...next, latitude: 33.5004 }; // about 44 m
  assert.equal(shareTowardNextStop(current, close, { latitude: 33.5002, longitude: 126.5 }), undefined);
});
