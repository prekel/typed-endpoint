// This module keeps its local Status name for a string enum. In assertions.ts
// Status is the tuple variant and this same StatusT is imported as JobStatus.
import type { ManualJob, StatusT as Status } from './.generated/ManualJob.js';

const state: Status = 'Pending';
const job: ManualJob = { state, previous: 'Done' };

// @ts-expect-error The tuple representation belongs to the other Status.
const invalid: Status = ['Pending'];
