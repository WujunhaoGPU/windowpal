// Compatibility exports. Timing and annotations have ONE source, shared with iOS.
import {performances,target} from './performance-catalog.mjs';
export const happyCurve = seconds => target(performances.get('happy'),seconds,'roll');
export const ropeCurve = seconds => target(performances.get('ropeSkipping'),seconds,'pitch');
