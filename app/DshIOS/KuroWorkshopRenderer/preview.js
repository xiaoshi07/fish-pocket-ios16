/* The desk pet preview in the workbench browser (fishpet://preview/, DeskPetPreviewServer.swift): the
   skin and keyboard an agent is writing, drawn by the renderer the app draws desk pets with and going
   through the pet's motions. The app puts what to show into the page as #preview. */
(async () => {
  const preview = JSON.parse(document.getElementById('preview').textContent);
  const { cat, keyboard } = preview;
  const problems = preview.problems.slice();
  if (cat.text !== null) {
    const checked = checkPet(cat.text);
    if (checked.status === 'ok') cat.name = checked.name;
    else problems.push(`${cat.file || 'The desk pet in use'}: ${checked.error || checked.status}`);
  }
  const canvas = document.querySelector('canvas');
  const names = document.getElementById('names');

  const closeup = document.getElementById('closeup');

  function refuse() {
    canvas.hidden = true;
    closeup.hidden = true;
    document.getElementById('closeup-label').hidden = true;
    const box = document.getElementById('problems');
    box.textContent = 'Not drawn.\n' + problems.join('\n');
    box.hidden = false;
    document.title = 'Desk pet preview: not drawn';
  }

  if (problems.length) return refuse();
  const status = await configurePet(cat.text ?? '', keyboard.text ?? '');
  if (status !== 'ok') {
    problems.push(`${cat.file || 'The desk pet in use'}: ${status}`);
    return refuse();
  }
  names.textContent = keyboard.name ? `${cat.name} · ${keyboard.name}` : cat.name;
  document.title = names.textContent;

  // The keyboard and mouse are small beside the cat, so they are shown again close up, copied from
  // the pet's canvas every frame. The box is in the renderer's 360 x 320 scene.
  const box = { x: 56, y: 234, width: 240, height: 68 };
  const scale = canvas.width / 360;
  const zoomed = closeup.getContext('2d');
  zoomed.imageSmoothingQuality = 'high';
  (function copy() {
    zoomed.clearRect(0, 0, closeup.width, closeup.height);
    zoomed.drawImage(canvas, box.x * scale, box.y * scale, box.width * scale, box.height * scale,
      0, 0, closeup.width, closeup.height);
    requestAnimationFrame(copy);
  })();

  // The motions a conversation puts the pet through, in turn; `?pose=` holds one.
  const motions = preview.pose ? [[preview.pose, 0]] : [
    ['coding', 5000], ['thinking', 3000], ['celebrating', 2000], ['resting', 2500],
    ['playing', 3000], ['searching', 3000], ['waiting', 2500], ['standby', 5000],
  ];
  let index = 0;
  (function next() {
    const [motion, duration] = motions[index++ % motions.length];
    updatePet(motion, [], true);
    if (duration) setTimeout(next, duration);
  })();
})();
