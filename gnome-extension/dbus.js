import Gio from 'gi://Gio';
import GLib from 'gi://GLib';

const BUS_NAME = 'dev.soldunov.Skrepka';
const OBJECT_PATH = '/dev/soldunov/Skrepka';
const INTERFACE = 'dev.soldunov.Skrepka1';
const DOCUMENT_VERSION = 6;
const REPLY_TYPE = new GLib.VariantType('(s)');

/**
 * Calls one method on the daemon, activating it if needed, and logs a failure.
 *
 * @param {string} method - The D-Bus method name.
 * @param {GLib.Variant} parameters - The method's arguments.
 * @param {string} failureText - What the warning says when the call fails.
 */
function call(method, parameters, failureText) {
    Gio.DBus.session.call(
        BUS_NAME,
        OBJECT_PATH,
        INTERFACE,
        method,
        parameters,
        REPLY_TYPE,
        Gio.DBusCallFlags.NONE,
        15_000,
        null,
        (connection, result) => {
            try {
                connection.call_finish(result);
            } catch (error) {
                console.warn(`${failureText}: ${error.message}`);
            }
        }
    );
}

/**
 * Hands one clipboard change to the daemon.
 *
 * @param {Object<string, string>} representations - Base64 by media type.
 * @param {?string} sourceApplication - The app that was in front.
 * @param {boolean} isConcealed - Whether the content is secret.
 * @param {number} capturedAt - When the copy was made, in seconds since 1970.
 */
export function submit(representations, sourceApplication, isConcealed, capturedAt) {
    const request = JSON.stringify({
        version: DOCUMENT_VERSION,
        representations,
        sourceApplication,
        isConcealed,
        capturedAt,
    });

    call('Submit', new GLib.Variant('(s)', [request]), 'Skrepka clipboard submission failed');
}

/**
 * Tells the daemon whether the Shell extension is running.
 *
 * @param {boolean} active - Whether the extension is enabled.
 */
export function setShellExtensionActive(active) {
    call(
        'SetShellExtensionActive',
        new GLib.Variant('(b)', [active]),
        'Skrepka extension status update failed'
    );
}
