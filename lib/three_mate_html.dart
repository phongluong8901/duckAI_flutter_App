const String threeMateHtml = r'''
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0, user-scalable=no" />
  <style>
    * { box-sizing: border-box; }
    html, body {
      margin: 0;
      padding: 0;
      width: 100%;
      height: 100%;
      overflow: hidden;
      background: transparent !important;
    }
    canvas {
      display: block;
      width: 100% !important;
      height: 100% !important;
      background: transparent !important;
    }
  </style>
</head>
<body>
  <script src="https://cdn.jsdelivr.net/npm/three@0.149.0/build/three.min.js"></script>
  <script>
    if (typeof THREE === 'undefined') {
      console.error('Failed to load THREE.js from CDN');
    } else {
      const scene = new THREE.Scene();

    const camera = new THREE.PerspectiveCamera(
      36,
      window.innerWidth / window.innerHeight,
      0.1,
      100
    );
    camera.position.set(0, 0.35, 5.2);

    const renderer = new THREE.WebGLRenderer({
      alpha: true,
      antialias: true,
      premultipliedAlpha: false,
    });
    renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
    renderer.setSize(window.innerWidth, window.innerHeight);
    renderer.setClearColor(0x000000, 0);
    renderer.toneMapping = THREE.ACESFilmicToneMapping;
    renderer.toneMappingExposure = 1.15;
    document.body.appendChild(renderer.domElement);

    // Studio 3-point lighting
    const ambient = new THREE.AmbientLight(0xffffff, 0.9);
    scene.add(ambient);

    const keyLight = new THREE.DirectionalLight(0xffffff, 1.5);
    keyLight.position.set(3, 5, 4);
    scene.add(keyLight);

    const rimLight = new THREE.DirectionalLight(0x80d8ff, 1.1);
    rimLight.position.set(-4, 3, -3);
    scene.add(rimLight);

    const fillLight = new THREE.PointLight(0xffb3d9, 0.7, 10);
    fillLight.position.set(0, -2, 3);
    scene.add(fillLight);

    // Materials (changeable live from Flutter)
    const bodyMat = new THREE.MeshPhysicalMaterial({
      color: 0x6ec6ff,
      roughness: 0.22,
      metalness: 0.1,
      clearcoat: 0.85,
      clearcoatRoughness: 0.15,
    });

    const accentMat = new THREE.MeshPhysicalMaterial({
      color: 0x42a5f5,
      roughness: 0.25,
      metalness: 0.15,
      clearcoat: 0.7,
    });

    const whiteMat = new THREE.MeshPhysicalMaterial({
      color: 0xf7fbff,
      roughness: 0.2,
      metalness: 0.05,
      clearcoat: 0.6,
    });

    const visorMat = new THREE.MeshPhysicalMaterial({
      color: 0x161c2c,
      roughness: 0.08,
      metalness: 0.35,
      clearcoat: 1.0,
    });

    const eyeMat = new THREE.MeshStandardMaterial({
      color: 0x7ef9ff,
      emissive: 0x40e0ff,
      emissiveIntensity: 1.4,
      roughness: 0.1,
    });

    const blushMat = new THREE.MeshStandardMaterial({
      color: 0xff80ab,
      emissive: 0xff4081,
      emissiveIntensity: 0.7,
      roughness: 0.3,
    });

    const haloMat = new THREE.MeshStandardMaterial({
      color: 0xffe082,
      emissive: 0xffca28,
      emissiveIntensity: 1.0,
      roughness: 0.2,
      metalness: 0.6,
    });

    // Character root
    const mascot = new THREE.Group();
    scene.add(mascot);

    // Head group
    const headGroup = new THREE.Group();
    headGroup.position.set(0, 0.58, 0);
    mascot.add(headGroup);

    // Head sphere (slightly wide chibi head)
    const head = new THREE.Mesh(new THREE.SphereGeometry(0.86, 36, 36), whiteMat);
    head.scale.set(1.08, 0.94, 0.96);
    headGroup.add(head);

    // Helmet cap
    const cap = new THREE.Mesh(
      new THREE.SphereGeometry(0.89, 36, 24, 0, Math.PI * 2, 0, Math.PI * 0.52),
      bodyMat
    );
    cap.scale.set(1.08, 0.96, 0.98);
    cap.position.set(0, 0.03, -0.02);
    headGroup.add(cap);

    // Cat ears
    const earGeo = new THREE.ConeGeometry(0.28, 0.56, 24);
    const innerEarGeo = new THREE.ConeGeometry(0.16, 0.34, 20);

    const leftEar = new THREE.Mesh(earGeo, accentMat);
    leftEar.position.set(-0.58, 0.78, 0.02);
    leftEar.rotation.z = 0.34;
    headGroup.add(leftEar);

    const leftInnerEar = new THREE.Mesh(innerEarGeo, blushMat);
    leftInnerEar.position.set(-0.56, 0.74, 0.11);
    leftInnerEar.rotation.z = 0.34;
    headGroup.add(leftInnerEar);

    const rightEar = new THREE.Mesh(earGeo, accentMat);
    rightEar.position.set(0.58, 0.78, 0.02);
    rightEar.rotation.z = -0.34;
    headGroup.add(rightEar);

    const rightInnerEar = new THREE.Mesh(innerEarGeo, blushMat);
    rightInnerEar.position.set(0.56, 0.74, 0.11);
    rightInnerEar.rotation.z = -0.34;
    headGroup.add(rightInnerEar);

    // Visor screen on face
    const visor = new THREE.Mesh(new THREE.SphereGeometry(0.72, 32, 32), visorMat);
    visor.scale.set(1.02, 0.7, 0.55);
    visor.position.set(0, -0.05, 0.48);
    headGroup.add(visor);

    // Glowing eyes
    const eyeGeo = new THREE.CapsuleGeometry(0.085, 0.1, 8, 16);
    const leftEye = new THREE.Mesh(eyeGeo, eyeMat);
    leftEye.position.set(-0.26, -0.02, 0.85);
    headGroup.add(leftEye);

    const rightEye = new THREE.Mesh(eyeGeo, eyeMat);
    rightEye.position.set(0.26, -0.02, 0.85);
    headGroup.add(rightEye);

    // Blush dots
    const blushGeo = new THREE.SphereGeometry(0.075, 16, 16);
    const leftBlush = new THREE.Mesh(blushGeo, blushMat);
    leftBlush.scale.set(1.3, 0.65, 0.4);
    leftBlush.position.set(-0.44, -0.18, 0.78);
    headGroup.add(leftBlush);

    const rightBlush = new THREE.Mesh(blushGeo, blushMat);
    rightBlush.scale.set(1.3, 0.65, 0.4);
    rightBlush.position.set(0.44, -0.18, 0.78);
    headGroup.add(rightBlush);

    // Floating halo ring
    const halo = new THREE.Mesh(new THREE.TorusGeometry(0.46, 0.045, 16, 48), haloMat);
    halo.position.set(0, 1.24, 0);
    halo.rotation.x = Math.PI / 2 - 0.15;
    headGroup.add(halo);

    // Chubby body
    const body = new THREE.Mesh(new THREE.CapsuleGeometry(0.45, 0.32, 16, 32), bodyMat);
    body.position.set(0, -0.52, 0);
    mascot.add(body);

    // Belly chest badge
    const belly = new THREE.Mesh(new THREE.SphereGeometry(0.32, 24, 24), whiteMat);
    belly.scale.set(1.0, 1.05, 0.55);
    belly.position.set(0, -0.52, 0.3);
    mascot.add(belly);

    // Stubby arms
    const armGeo = new THREE.CapsuleGeometry(0.14, 0.24, 12, 20);
    const leftArm = new THREE.Mesh(armGeo, whiteMat);
    leftArm.position.set(-0.6, -0.45, 0.08);
    leftArm.rotation.z = 0.55;
    mascot.add(leftArm);

    const rightArm = new THREE.Mesh(armGeo, whiteMat);
    rightArm.position.set(0.6, -0.45, 0.08);
    rightArm.rotation.z = -0.55;
    mascot.add(rightArm);

    // Tiny feet
    const footGeo = new THREE.SphereGeometry(0.16, 16, 16);
    const leftFoot = new THREE.Mesh(footGeo, accentMat);
    leftFoot.scale.set(0.95, 0.75, 1.25);
    leftFoot.position.set(-0.24, -1.04, 0.08);
    mascot.add(leftFoot);

    const rightFoot = new THREE.Mesh(footGeo, accentMat);
    rightFoot.scale.set(0.95, 0.75, 1.25);
    rightFoot.position.set(0.24, -1.04, 0.08);
    mascot.add(rightFoot);

    // Animation state
    let jumpProgress = 1;
    let blinkTimer = 0;

    window.triggerJump = () => {
      jumpProgress = 0;
    };

    window.setThemeColor = (bodyHex, accentHex) => {
      bodyMat.color.set(bodyHex);
      accentMat.color.set(accentHex);
    };

    const clock = new THREE.Clock();

    function animate() {
      requestAnimationFrame(animate);
      const dt = Math.min(clock.getDelta(), 0.05);
      const t = clock.elapsedTime;

      // Gentle floating & breathing
      const floatY = Math.sin(t * 2.4) * 0.14;
      let jumpY = 0;
      let spinY = Math.sin(t * 1.1) * 0.24;

      if (jumpProgress < 1) {
        jumpProgress = Math.min(1, jumpProgress + dt * 1.7);
        jumpY = Math.sin(jumpProgress * Math.PI) * 0.65;
        spinY = jumpProgress * Math.PI * 2;
      }

      mascot.position.y = floatY + jumpY;
      mascot.rotation.y = spinY;

      // Cute head tilt & arm wave
      headGroup.rotation.z = Math.sin(t * 1.8) * 0.06;
      leftArm.rotation.z = 0.55 + Math.sin(t * 3.2) * 0.25;
      rightArm.rotation.z = -0.55 - Math.sin(t * 3.2 + 0.6) * 0.25;

      // Halo spin
      halo.rotation.z = t * 1.6;
      halo.position.y = 1.24 + Math.sin(t * 3.0) * 0.04;

      // Blinking eyes every ~3.2s
      blinkTimer += dt;
      let eyeScaleY = 1.0;
      if (jumpProgress < 1) {
        eyeScaleY = 0.35; // happy squint during jump
      } else if (blinkTimer > 3.2) {
        eyeScaleY = 0.12;
        if (blinkTimer > 3.35) blinkTimer = 0;
      }
      leftEye.scale.y = eyeScaleY;
      rightEye.scale.y = eyeScaleY;

      renderer.render(scene, camera);
    }

    animate();

    window.addEventListener('resize', () => {
      camera.aspect = window.innerWidth / window.innerHeight;
      camera.updateProjectionMatrix();
      renderer.setSize(window.innerWidth, window.innerHeight);
    });
    }
  </script>
</body>
</html>
''';
