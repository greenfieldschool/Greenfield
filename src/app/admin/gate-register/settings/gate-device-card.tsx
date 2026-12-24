"use client";

import { useState, useTransition } from "react";
import { Card, CardBody, CardHeader } from "@/components/ui/card";
import { Alert } from "@/components/ui/alert";
import { Badge } from "@/components/ui/badge";
import { buttonClasses } from "@/components/ui/button";
import SubmitButton from "@/components/submit-button";
import ConfirmSubmitButton from "@/components/confirm-submit-button";
import { formatLagosDateTime } from "@/lib/lagos-dates";
import { GATE_DEVICE_LIMITS, clockLabel, type GateDeviceRow } from "@/lib/learner-gate";
import { changeGateDeviceLimitAction, makeGateDeviceCode, switchOffGateDeviceAction } from "../actions";

// One approved gate device (24 Dec 2026): the security post's old iPad has no GPS, so it may use a less exact
// reading. The code is shown here once and never goes in a web address or a message.

function LimitSelect({ id, value, isNew = false }: { id: string; value: number; isNew?: boolean }) {
  const options = GATE_DEVICE_LIMITS.includes(value) ? GATE_DEVICE_LIMITS : [...GATE_DEVICE_LIMITS, value].sort((a, b) => a - b);
  return (
    <select id={id} name="limit" defaultValue={value} className="gf-select mt-1">
      {options.map((m) => (
        <option key={m} value={m}>
          Within {m} m{m === 100 && isNew ? " (start here)" : m === 200 ? " (the most allowed)" : ""}
        </option>
      ))}
    </select>
  );
}

export function GateDeviceCard({ device, waiting }: { device: GateDeviceRow | null; waiting: GateDeviceRow | null }) {
  const [made, setMade] = useState<{ code: string; until: string; name: string } | null>(null);
  const [error, setError] = useState("");
  const [open, setOpen] = useState(!device);
  const [pending, startTransition] = useTransition();
  // Once the code has been used on the device, the refreshed page shows the device instead.
  const showCode = made && (!device || device.name !== made.name || waiting);

  return (
    <Card>
      <CardHeader
        title="Gate device"
        description="One device at the security post that may sign learners in with a less exact location. Every other device, and all staff sign-in, needs 50 m or better."
      />
      <CardBody>
        <div className="space-y-5">
          {device ? (
            <div className="space-y-4">
              <div>
                <p className="flex flex-wrap items-center gap-2 font-semibold text-slate-900">
                  {device.name} <Badge tone="green">Approved</Badge>
                </p>
                <p className="mt-1 text-sm text-slate-600">
                  Approved {formatLagosDateTime(device.paired_at)}
                  {device.approved_by_name ? ` with a code from ${device.approved_by_name}` : ""}
                  {device.paired_by_name ? `, typed by ${device.paired_by_name}` : ""}.{" "}
                  {device.last_used_at
                    ? `Last used ${formatLagosDateTime(device.last_used_at)}, location to within ${device.last_accuracy_m ?? "?"} m.`
                    : "Not used yet."}
                </p>
              </div>
              <div className="flex flex-wrap items-end gap-3">
                <form key={device.max_accuracy_m} action={changeGateDeviceLimitAction} className="flex flex-wrap items-end gap-3">
                  <input type="hidden" name="id" value={device.id} />
                  <div>
                    <label htmlFor="gate-limit" className="gf-label">
                      Accept a location
                    </label>
                    <LimitSelect id="gate-limit" value={device.max_accuracy_m} />
                  </div>
                  <SubmitButton variant="secondary">Save limit</SubmitButton>
                </form>
                <form action={switchOffGateDeviceAction}>
                  <input type="hidden" name="id" value={device.id} />
                  <ConfirmSubmitButton
                    className={buttonClasses({ variant: "danger" })}
                    confirmMessage={`Switch off ${device.name} as the gate device? From the next entry it needs a location within 50 m, like any other device.`}
                  >
                    Switch off
                  </ConfirmSubmitButton>
                </form>
              </div>
              <p className="gf-hint">
                The device must still be inside the school compound. If it is lost or stolen, switch it off here, then change the Security account&apos;s
                password.
              </p>
            </div>
          ) : (
            <p className="text-sm text-slate-600">No gate device is approved, so every device needs a location within 50 m.</p>
          )}

          {showCode && made ? (
            <div aria-live="polite">
              <Alert tone="success" title={`Code for ${made.name}`}>
                <p className="my-2 text-3xl font-semibold tracking-widest">
                  {made.code.slice(0, 4)} {made.code.slice(4)}
                </p>
                <ol className="list-decimal space-y-1 pl-5">
                  <li>On the gate device, sign in with the Security account and open Learner gate.</li>
                  <li>At the bottom of the page, press &ldquo;Make this the gate device&rdquo;.</li>
                  <li>Type this code before {clockLabel(made.until)}. It works once, and only on one device.</li>
                </ol>
                <p className="mt-2">Give it only to the person setting up the device. It won&apos;t be shown again.</p>
              </Alert>
            </div>
          ) : waiting?.code_expires_at && new Date(waiting.code_expires_at).getTime() > Date.now() ? (
            <Alert tone="info">
              A code for {waiting.name} is waiting to be typed on the device, until {clockLabel(waiting.code_expires_at)}. If you&apos;ve lost it, make a new
              one.
            </Alert>
          ) : null}

          {open ? (
            <form
              className="grid gap-4 sm:grid-cols-2"
              onSubmit={(e) => {
                e.preventDefault();
                const f = new FormData(e.currentTarget);
                const name = String(f.get("name") ?? "").trim();
                setError("");
                startTransition(async () => {
                  const res = await makeGateDeviceCode(name, Number(f.get("limit")));
                  if (res.ok) {
                    setMade({ code: res.code, until: res.until, name });
                    setOpen(false);
                  } else setError(res.error);
                });
              }}
            >
              <div>
                <label htmlFor="gate-device-name" className="gf-label">
                  Device name
                </label>
                <input id="gate-device-name" name="name" required maxLength={60} defaultValue="Security post iPad" className="gf-input mt-1" />
              </div>
              <div>
                <label htmlFor="gate-new-limit" className="gf-label">
                  Accept a location
                </label>
                <LimitSelect id="gate-new-limit" value={100} isNew />
                <p className="gf-hint mt-1">Raise it only if the device is often refused at the gate.</p>
              </div>
              {device ? (
                <p className="text-sm text-slate-600 sm:col-span-2">{device.name} keeps working until the new device&apos;s code is typed in. Then it stops.</p>
              ) : null}
              {error ? (
                <p role="alert" className="text-sm font-medium text-rose-700 sm:col-span-2">
                  {error}
                </p>
              ) : null}
              <div className="sm:col-span-2">
                <button type="submit" className={buttonClasses({})} disabled={pending}>
                  {pending ? "Making the code…" : "Make a code"}
                </button>
              </div>
            </form>
          ) : (
            <button type="button" className={buttonClasses({ variant: "secondary" })} onClick={() => setOpen(true)}>
              {device ? "Approve a different device" : "Make a new code"}
            </button>
          )}
        </div>
      </CardBody>
    </Card>
  );
}
