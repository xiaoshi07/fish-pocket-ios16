/* Native callers pass JSON strings and key labels through WebKit arguments. */
(() => {
  const context = document.querySelector('canvas').getContext('2d');
  const renderer = KuroRenderer;
  const classic = { formatVersion: 1, name: 'KuroCat', palette: { body: '#161618', whiskers: '#E0E6EBAD', crease: '#D1EBE3C2' }, idleLegs: 'chest' };
  const keys = new Map(renderer.KEYCAPS.map(cap => [cap.legend === 'space' ? 'SPACE' : cap.legend, cap]));
  const workKeys = ['F', 'J', 'D', 'K'].map(label => keys.get(label));
  let skin, state, theme, lastTime = 0, motionStart = 0, activity = 'resting';
  let running = false, frame = 0, idleTimer = null, pendingKey = null, loadRevision = 0;
  let drag = null, hopStart = null;
  let leftTapUntil = 0, rightTapUntil = 0;
  let nextWorkTap = 0, workKeyIndex = 0;
  let lastKey = null, velocity = {};
  const hopTakeoff = 0.14, hopLanding = 0.56, hopDuration = 0.82;
  const typingLookDuration = 650, typingLeanDuration = 140, keyFreshness = 120;

  function spring(field, target, dt, stiffness, damping) {
    // Substep after a slow frame so the desktop spring remains stable at high stiffness.
    const steps = Math.max(1, Math.ceil(dt * 60));
    for (let i = 0; i < steps; i++) {
      [state[field], velocity[field]] = renderer.stepSpring(
        state[field], velocity[field] || 0, target, dt / steps, stiffness, damping
      );
    }
  }

  function updateLook(now, dt, elapsed, thinking, yawn, playLift) {
    const age = lastKey ? now - lastKey.time : Infinity;
    const key = !drag && age < typingLookDuration ? lastKey.point : null;
    const typing = key && age < typingLeanDuration;
    const coding = !drag && activity === 'coding';
    const seatX = renderer.SEAT_ANCHOR.x;
    // The desktop averages the typing paw with the other paw at the seat origin.
    const lean = typing ? (key.x - seatX) * 0.5 : 0;
    spring('bodyShiftX', lean * 0.14, dt, 140, 18);
    spring('bodyTilt', lean * 0.0011, dt, 140, 18);
    const workNod = coding && !key ? 1.5 + 1.5 * Math.sin(elapsed * 10) : 0;
    spring('headOffsetY', playLift + (typing ? 3.5 : workNod), dt, 180, 19);

    const yaw = key ? Math.max(-0.85, Math.min(0.85, (key.x - seatX - state.bodyShiftX) / 95))
      : drag ? 0 : activity === 'waiting' ? 0.2
        : activity === 'searching' ? Math.sin(elapsed * 5) * 0.4 : 0;
    const pitch = key ? Math.max(-0.3, Math.min(0.92, (key.y - 124 - state.headOffsetY) / 125))
      : coding ? 0.38 : thinking ? -0.62 : yawn ? -0.28 : 0;
    spring('headYaw', yaw, dt, 88, 14.5);
    spring('headPitch', pitch, dt, 88, 14.5);
    const tilt = key ? lean * 0.0011 * 0.45 + state.headYaw * (0.11 - 0.04 * state.headPitch)
      : thinking ? 0.12 + 0.035 * Math.sin(elapsed * 2.4) : 0;
    spring('headTilt', tilt, dt, 130, 16);
    spring('eyeGazeX', key ? yaw * 0.88 : thinking ? 0.48 + 0.14 * Math.sin(elapsed * 2.1) : yaw, dt, 210, 21);
    spring('eyeGazeY', key || coding ? pitch * 0.85 : thinking ? -0.76 : 0, dt, 210, 21);
  }

  function ease(value) {
    const t = Math.max(0, Math.min(1, value));
    return t * t * (3 - 2 * t);
  }

  function pulse(time, start, peak, end) {
    return ease((time - start) / (peak - start)) * (1 - ease((time - peak) / (end - peak)));
  }

  function updateHop(now, dt) {
    const time = hopStart === null ? hopDuration : (now - hopStart) / 1000;
    const flight = Math.max(0, Math.min(1, (time - hopTakeoff) / (hopLanding - hopTakeoff)));
    state.celebrationLift = 30 * 4 * flight * (1 - flight);

    const crouch = pulse(time, 0, 0.10, hopTakeoff);
    const landing = pulse(time, hopLanding, 0.63, 0.75);
    const stretch = pulse(time, 0.11, 0.22, 0.39);
    const firstPaw = pulse(time, 0.12, 0.33, hopLanding);
    const secondPaw = pulse(time, 0.16, 0.39, 0.61);
    const tail = pulse(time, 0.19, 0.47, 0.75);
    const settle = 1 - Math.exp(-dt * 24);
    state.bodySquash += (1 - 0.12 * crouch - 0.13 * landing + 0.08 * stretch - state.bodySquash) * settle;
    state.hopLeftPaw += (firstPaw - state.hopLeftPaw) * settle;
    state.hopRightPaw += (secondPaw - state.hopRightPaw) * settle;
    state.hopTail += (tail - state.hopTail) * settle;
    const headDip = 4 * crouch - 3 * stretch + 4 * landing;
    state.hopHead += (headDip - state.hopHead) * settle;
    if (time >= hopDuration) hopStart = null;
  }

  function releasePaw(paw, rest, dt) {
    const decay = Math.exp(-dt * 21);
    paw.x = rest.x + (paw.x - rest.x) * decay;
    paw.y = rest.y + (paw.y - rest.y) * decay;
    return Math.hypot(paw.x - rest.x, paw.y - rest.y) > 0.75;
  }

  function tapKey(cap, now, showInputFeedback) {
    const leftPaw = state.leftPaw, rightPaw = state.rightPaw;
    renderer.triggerKeyTap(state, skin, cap, showInputFeedback);
    if (state.leftPaw !== leftPaw) leftTapUntil = now + 65;
    if (state.rightPaw !== rightPaw) rightTapUntil = now + 65;
  }

  function draw() {
    renderer.drawScene(context, skin, state, { kbTheme: theme, whiteOutline: true });
  }

  function cancelDraw() {
    if (frame) cancelAnimationFrame(frame);
    if (idleTimer !== null) clearTimeout(idleTimer);
    frame = 0;
    idleTimer = null;
  }

  function requestDraw() {
    if (idleTimer !== null) {
      clearTimeout(idleTimer);
      idleTimer = null;
    }
    if (!frame) frame = requestAnimationFrame(animate);
  }

  function animate(now) {
    frame = 0;
    if (!running || !skin) return;
    const clockDelta = Math.min(0.15, (now - (lastTime || now)) / 1000);
    const dt = Math.min(0.033, clockDelta);
    lastTime = now;
    state.time += clockDelta;
    const landing = !drag && state.scruffDrag > 0;
    const standby = activity === 'standby' && !drag && !landing;
    if (pendingKey && now - pendingKey.time > keyFreshness) pendingKey = null;
    if (!drag && !landing && pendingKey) {
      tapKey(pendingKey.cap, now, true);
      pendingKey = null;
    } else if (!drag && !landing && hopStart === null && activity === 'coding' && now >= nextWorkTap &&
               (!lastKey || now - lastKey.time >= typingLookDuration)) {
      tapKey(workKeys[workKeyIndex], now, false);
      workKeyIndex = (workKeyIndex + 1) % workKeys.length;
      nextWorkTap = now + 280;
    }
    if (state.leftPawActive && now >= leftTapUntil) {
      state.leftPawActive = releasePaw(state.leftPaw, renderer.LEFT_PAW_REST, dt);
    }
    if (state.rightPawActive && now >= rightTapUntil) {
      state.rightPawActive = releasePaw(state.rightPaw, renderer.RIGHT_PAW_REST, dt);
    }
    const feedbackFade = Math.exp(-dt * 8);
    for (const key of Object.keys(state.keyGlow)) {
      state.keyGlow[key] *= feedbackFade;
      if (state.keyGlow[key] < 0.01) delete state.keyGlow[key];
    }
    state.earTwitch *= feedbackFade;
    state.tailPhase += dt * 1.55;
    const elapsed = (now - motionStart) / 1000;
    const thinking = activity === 'thinking' && !drag;
    const yawn = standby && elapsed < 1;
    const sleeping = standby && elapsed >= 1.5;
    const blink = pulse(state.time % 4, 2.93, 3.00, 3.13);
    const lids = sleeping ? 1 : Math.max(blink, state.yawnAmount * 0.55);
    state.sleepiness += ((sleeping ? 1 : 0) - state.sleepiness) * (1 - Math.exp(-dt * 5));
    state.blinkProgress += (lids - state.blinkProgress) * (1 - Math.exp(-dt * 18));
    const playTime = (elapsed % 1.2) / 0.85;
    const playLift = activity === 'playing' && !drag && playTime < 1 ? -16 * Math.sin(Math.PI * playTime) : 0;
    updateLook(now, dt, elapsed, thinking, yawn, playLift);
    updateHop(now, dt);
    const damping = Math.exp(-dt * 8);
    state.dragSwingTarget *= damping;
    state.dragSwingYTarget *= damping;
    renderer.stepPhysicsExtras(state, skin, drag ? 'drag' : sleeping ? 'sleep' : yawn ? 'yawn' : 'idle', dt, false);
    draw();
    const quietPose = activity === 'resting' || activity === 'celebrating' || (sleeping && elapsed > 2.5);
    const recentKey = lastKey && now - lastKey.time < 1000;
    if (quietPose && !drag && state.scruffDrag === 0 && !pendingKey && !recentKey && hopStart === null && elapsed > 0.8) {
      idleTimer = setTimeout(requestDraw, 100);
    } else {
      requestDraw();
    }
  }

  /// Why this page cannot draw a skin, or null. The reason is for whoever wrote the file (an agent
  /// through `desk-pet add`), so it says what to change; the validator's own messages are Chinese.
  function skinProblem(raw) {
    // These styles are drawn from picture atlases the workshop site hosts and this app does not ship.
    if (['beagle', 'damiao', 'naimi'].includes(raw && raw.renderStyle)) {
      return { status: 'artwork', error: `renderStyle "${raw.renderStyle}" is not drawn in this app; leave it out` };
    }
    const check = KuroSpec.validateRawSkin(raw);
    if (!check.ok) return { status: 'invalid', error: check.error };
    if (raw.minAppVersion && KuroSpec.compareVersions(raw.minAppVersion, KuroSpec.NEXT_APP_VERSION) > 0) {
      return { status: 'newer', error: `minAppVersion ${raw.minAppVersion} is newer than this app draws (${KuroSpec.NEXT_APP_VERSION})` };
    }
    if ((raw.decorations || []).some(deco => !/^(?:data:image\/png;base64,)?[A-Za-z0-9+/=]+$/.test(deco.png))) {
      return { status: 'invalid', error: 'decorations[].png must be base64 PNG data' };
    }
    return null;
  }

  /// Part textures are drawn once the renderer has decoded them, so wait for that before the first frame.
  async function partTexturesReady(resolved) {
    const sources = Object.values(resolved.partTextures || {}).filter(Boolean);
    if (!sources.length) return;
    await Promise.all(sources.map(data => {
      const image = new Image();
      image.src = 'data:image/png;base64,' + data;
      return image.decode().catch(() => {});
    }));
    renderer.preloadPartTextures(resolved);
    await new Promise(done => setTimeout(done, 50));
  }

  window.checkPet = skinJSON => {
    let raw;
    try { raw = JSON.parse(skinJSON); } catch (error) { return { status: 'invalid', error: 'not JSON: ' + error.message }; }
    return skinProblem(raw) || { status: 'ok', name: raw.name.trim() };
  };

  window.configurePet = async (skinJSON, keyboardJSON) => {
    const revision = ++loadRevision;
    cancelDraw();
    const raw = skinJSON ? JSON.parse(skinJSON) : classic;
    const problem = skinProblem(raw);
    if (problem) return problem.status;
    const resolved = KuroSpec.resolveSkin(raw);
    await Promise.all([renderer.preloadDecorations(resolved.decorations), partTexturesReady(resolved)]);
    if (revision !== loadRevision) return 'invalid';
    skin = resolved;
    theme = 'classicMilk';
    if (keyboardJSON) {
      theme = 'pocketWorkshop';
      renderer.registerKeyboardTheme(theme, JSON.parse(keyboardJSON).colors);
    }
    state = renderer.createDefaultState();
    lastKey = null;
    velocity = {};
    drag = null;
    activity = 'resting';
    hopStart = null;
    pendingKey = null;
    leftTapUntil = rightTapUntil = 0;
    nextWorkTap = workKeyIndex = 0;
    lastTime = 0;
    motionStart = performance.now();
    draw();
    if (running) requestDraw();
    return 'ok';
  };

  window.updatePet = (newActivity, keyLabels, animatePet, dragPosition = null) => {
    if (!skin) return;
    if (dragPosition) {
      if (drag) {
        if (drag.x !== dragPosition.x) {
          state.dragSwingTarget = Math.max(-0.92, Math.min(0.92, (drag.x - dragPosition.x) * 5));
        }
        if (drag.y !== dragPosition.y) {
          state.dragSwingYTarget = Math.max(-0.78, Math.min(0.78, (drag.y - dragPosition.y) * 4));
        }
      } else {
        pendingKey = null;
        state.dragSwingTarget = 0;
        state.dragSwingYTarget = 0;
        state.scruffDrag = 1;
      }
    }
    drag = dragPosition;
    const now = performance.now();
    const label = animatePet && !drag ? keyLabels.findLast(label => keys.has(label)) : undefined;
    if (hopStart !== null && (newActivity !== 'celebrating' || label !== undefined) &&
        lastTime < hopStart + hopTakeoff * 1000) {
      // Cancel before the cat has visibly taken off. An airborne cat still lands.
      hopStart = null;
    }
    if (newActivity !== activity) {
      if (activity === 'standby') state.sleepiness = 0;
      if (newActivity === 'celebrating' && animatePet && !drag && state.scruffDrag === 0 &&
          label === undefined && hopStart === null) {
        hopStart = now;
      }
      activity = newActivity;
      motionStart = now;
      nextWorkTap = now;
      workKeyIndex = 0;
    }
    if (drag) lastKey = null;
    if (label !== undefined) {
      const cap = keys.get(label);
      // Treat input as a live pose. Replace any key we have not drawn yet.
      lastKey = { point: renderer.keycapPoint(cap), time: now };
      pendingKey = { cap, time: now };
    }
    if (animatePet) {
      if (!running) {
        lastTime = 0;
        motionStart = now;
      }
      requestDraw();
      if (drag && !state.isScruffDragging) {
        hopStart = null;
        state.celebrationLift = 0;
        renderer.stepPhysicsExtras(state, skin, 'drag', 0.001);
        draw();
      }
    } else {
      cancelDraw();
      pendingKey = null;
      hopStart = null;
      state = renderer.createDefaultState();
      lastKey = null;
      velocity = {};
      if (drag) {
        state.scruffDrag = 1;
        renderer.stepPhysicsExtras(state, skin, 'drag', 0.001);
      } else if (activity === 'waiting') {
        state.headYaw = state.eyeGazeX = 0.2;
      }
      draw();
    }
    running = animatePet;
  };

  window.petThumbnail = () => context.canvas.toDataURL('image/png').split(',')[1];
})();
