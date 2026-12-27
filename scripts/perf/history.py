"""Writes a synthetic Edison history: history.json, images and search vectors.

    history.py DATA_FOLDER COUNT IMAGES_FOLDER [text]

The same COUNT always gives the same history. The mix is 55% text, 15% links, 10% code, 5% files and 15% screenshots
that Vision has already read. With "text", the files and
screenshots become text too, as for someone who only copies text. Everything is marked analysed, so no background work runs while Edison is timed.
"""
import array, json, math, os, random, sys, time, uuid

RARE = "zephyrquartz"  # in the recognised text of five screenshots and nowhere else
WORDS = """the invoice meeting notes update server deploy branch merge review design colour screen capture clipboard history
search window button release build error warning network request response customer order payment total amount address phone
email subject please thanks tomorrow morning project budget report quarter revenue launch team question answer option value
function return string number array index object class import error message status pending complete failed retry timeout
hello world music travel ticket flight hotel booking restaurant garden kitchen window water paper green light street""".split()


def main(folder, count, images, only_text=False):
    rng = random.Random(count)
    vectors, pictures = os.path.join(folder, "intelligence"), os.path.join(folder, "images")
    for path in (vectors, pictures):
        os.makedirs(path, exist_ok=True)
    samples = sum(name.endswith("-thumb.png") for name in os.listdir(images))
    start = time.time() - 978307200
    words = lambda n: " ".join(rng.choices(WORDS, k=n))
    apps = [("com.apple.Safari", "Safari"), ("com.apple.dt.Xcode", "Xcode"), ("com.apple.Notes", "Notes"), ("com.apple.Terminal", "Terminal")]
    items = []
    for index in range(count):
        item_id = str(uuid.UUID(int=rng.getrandbits(128), version=4)).upper()
        app = rng.choice(apps)
        item = {"id": item_id, "createdAt": start - index * 60, "isFavorite": index % 50 == 0,
                "sourceApplication": {"bundleIdentifier": app[0], "localizedName": app[1]}}
        done = {"textModelPass": 1, "searchVectorPass": 1}
        roll = rng.random()
        if roll < 0.55 or (only_text and roll >= 0.80):
            length = min(3000, max(2, int(rng.lognormvariate(math.log(25), 1.1))))
            item["payload"] = {"text": {"_0": f"{index} " + words(length)}}
            done["topics"] = rng.sample(WORDS, 2)
        elif roll < 0.70:
            item["payload"] = {"text": {"_0": f"https://example.com/{rng.choice(WORDS)}/{index}?q={rng.choice(WORDS)}"}}
        elif roll < 0.80:
            lines = [f"    let {rng.choice(WORDS)}{n} = {rng.choice(WORDS)}({n})" for n in range(rng.randint(3, 60))]
            item["payload"] = {"text": {"_0": f"func f{index}() {{\n" + "\n".join(lines) + "\n}"}}
        elif roll < 0.85:
            item["payload"] = {"fileURL": {"_0": f"file:///Users/Shared/{rng.choice(WORDS)}-{index}.pdf"}}
        else:
            names = (f"{item_id}.png", f"{item_id}-thumb.png")
            for name, suffix in zip(names, (".png", "-thumb.png")):
                os.link(os.path.join(images, f"{index % samples}{suffix}"), os.path.join(pictures, name))
            item["payload"] = {"image": {"_0": {"imagePath": names[0], "thumbnailPath": names[1]}}}
            done.update(visionPass=1, imageLabels=["document", "screenshot"], recognizedText=words(rng.randint(50, 500))[:4000])
        item["intelligence"] = done
        with open(os.path.join(vectors, f"{item_id}.searchvector"), "wb") as file:
            values = [rng.gauss(0, 1) for _ in range(300)]
            norm = math.sqrt(sum(v * v for v in values))
            array.array("f", [v / norm for v in values]).tofile(file)
        items.append(item)
    for item in [i for i in items if "image" in i["payload"]][-5:]:
        item["intelligence"]["recognizedText"] += " " + RARE
    with open(os.path.join(folder, "history.json"), "w") as file:
        json.dump({"items": items, "collections": []}, file, ensure_ascii=False)


if __name__ == "__main__":
    main(sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4:] == ["text"])
