// Shared by the editor and plain-text note previews.
export const reference = /(!?)\[((?:\\[\\[\]]|[^\r\n\\[\]])+)\]\(\.\.\/attachments\/([A-Za-z0-9_-]+\/[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}(?:\.[a-z0-9]{1,16})?)\)/g;
export const attachmentName = label => label.replace(/\\([\\[\]])/g, '$1');
