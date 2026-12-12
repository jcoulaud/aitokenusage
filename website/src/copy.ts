export async function copyCommand(command: string, clipboard: Pick<Clipboard, "writeText"> | undefined) {
  if (!clipboard) return manualCopy;
  try {
    await clipboard.writeText(command);
    return "";
  } catch {
    return manualCopy;
  }
}

const manualCopy = "Couldn’t copy. Select the command above and press ⌘C.";
