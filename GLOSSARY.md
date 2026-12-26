# Skrepka

A clipboard history for macOS and Linux, synced between paired devices. These
are the words the code uses for it.

## Picker

**Picker selection**:
The one row the picker will paste. It stays on its clip when the list changes, and nothing is selected while a search waits for its results.

**Picker row**:
What the picker shows for one history entry and what it decides about it: subtitle, count badge, height and **Visual**.

**Visual**:
The thing that leads a **Picker row**, such as a picture, a fan of pictures, or a symbol.

## Clipboard

**Clipboard session**:
A live connection to a Linux clipboard that both watches it and offers content on it.

**Capture intake**:
The one path every capture decision goes through, whether the clipboard was watched or the content was submitted to Skrepka.

**Capture sink**:
Where the **Capture intake** sends what it lets through.

**Own write**:
A change Skrepka itself makes to the clipboard. It is never captured.
_Avoid_: echo

**Paste plan**:
What one history entry puts on the clipboard when it is pasted.

## History

**Clip**:
One entry of the history.

**Clip state**:
Everything a stored **Clip** says, without its identity or its bytes.

**History write**:
One change a history store owes after a merge: add a row, remove it, or store a record in its place.

**Proven kind**:
What copied files turned out to be once they were read, such as images. It is absent when they could not be read.

**Foreign row**:
A **Clip** recorded on another device, so its file paths name nothing on this one.

**Retention sweep**:
The pass that removes unpinned **Clips** past the item or age limit. It runs at launch, hourly and after a local copy.
_Avoid_: eviction, when the pass itself is meant

**Tombstone**:
A record that content was deleted, sent to peers so a later sync does not bring it back. Deletion makes one; a **Retention sweep** does not.

## Sync

**Sync session**:
Sync with every paired device: being found, pairing, serving, dialling and live push.

**Sync stack**:
Everything that exists only while sync is on. Turning sync off discards it.

**Presence**:
This device on the local network: the peers it sees and the record they find it by.

**Peer**:
Another device, paired, in sight, or both.

**Roster**:
The paired devices and what the user chose for each.

**Pairing window**:
The limited time in which a device that has never paired with this one may connect.

**Pairing desk**:
The **Pairing window** together with every **Proposal** in progress.

**Proposal**:
A pairing in progress, from the moment both screens can show its code until it is answered or refused.
_Avoid_: pending pairing

**One-sided pairing**:
The other device may list this one as paired although this one does not list it, and not because its user refused.

**Live push**:
Sending a new copy to a paired device's clipboard as it happens, apart from syncing history.

**Copy ticket**:
Marks one local copy from the moment it is seen until it is offered to peers, so a newer copy supersedes it.

## Device status and problems

**Link status**:
What this device's own connection to a paired device is doing: idle, connecting, up or failed.

**Link failure**:
Why that connection failed, told apart only as far as a user can act on it.

**Peer status**:
One sentence about a device, and how good that news is.

**Setting limit**:
A limit the user chooses, on history entries, their age, or the size of synced files. Zero is one of the choices.

**Finding**:
Something wrong on this machine that diagnostics report: a short headline and what to do about it.
