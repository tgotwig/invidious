# beard-detector

Tells Invidious which thumbnails show somebody with a beard, for the preference "Don't recommend videos with a beard on the thumbnail".

- Invidious loads the thumbnails and sends them: `curl --data-binary @test/beard.jpg http://localhost:8000` answers with `{"beard": 0.99}`.
- Invidious leaves out every video from 0.3 on. Moustaches and strong stubble count too.
- Everything runs on your own computer. The detector needs about 300 MB of memory and no internet, so put it in an internal network.

Set `beard_detector_url: http://beard-detector:8000` in the config of Invidious to use it. Then the preference appears, and a job checks all videos that could be recommended.

## How it works

1. [YuNet](https://huggingface.co/opencv/face_detection_yunet) (MIT) finds the faces. Very small ones are left out.
2. [CLIP ViT-B/32](https://huggingface.co/Xenova/clip-vit-base-patch32) (MIT) turns every face into 512 numbers.
3. `beard.json` has a weight for each of these numbers. They were trained with 1,201 faces from thumbnails, labeled by hand.

In a test with videos that it had never seen, it found 98 % of the beards, and 4 % of the thumbnails without one were left out by mistake. It only knows the thumbnail, not the video.

The pictures in `test` are official portraits of the US government (public domain): [1](https://commons.wikimedia.org/wiki/File:C._Everett_Koop,_1980s.jpg), [2](https://commons.wikimedia.org/wiki/File:Steven_Chu_official_portrait.jpg).
