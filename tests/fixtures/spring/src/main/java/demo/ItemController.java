package demo;

@RestController
@RequestMapping(Paths.ITEMS)
public class ItemController {
    private static final String BY_ID = "/{id}";

    @GetMapping(BY_ID)
    public Item one() { return null; }

    @DeleteMapping(BY_ID + "/tags")
    public void untag() {}
}
